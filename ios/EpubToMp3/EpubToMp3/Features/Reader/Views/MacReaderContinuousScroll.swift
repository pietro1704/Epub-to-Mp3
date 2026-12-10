#if os(macOS)
import AppKit

/// Whole-book scrolling for the Mac reader, the AppKit twin of `ReaderContinuousScroll`. The main
/// `MacReaderTextView` always holds the *active* chapter at document origin, so every existing offset,
/// anchor, highlight and follow path keeps working. Neighbouring chapters are plain sibling text views
/// that are subviews of the clip view, above (negative clip y, backed by `contentInsets.top`) and below
/// (`contentInsets.bottom`) the document. The shared Rust model, through `ReaderScrollPlanner`, decides
/// which chapters stay mounted and which chapter the viewport top belongs to.
///
/// The active chapter changes only when no live scroll is running (or when one ends); the swap and the
/// offset correction are one transaction, so it never moves the text on screen.
@MainActor
final class MacReaderContinuousScroll {
    private let scrollView: NSScrollView
    private let textView: NSTextView
    private let planner: ReaderScrollPlanner
    private let chapterCount: () -> Int
    private let render: (Int) -> NSAttributedString?
    /// Bookkeeping for the new active chapter; must re-fit the main text view.
    private let activated: (Int) -> Void

    private(set) var activeChapter: Int?
    private(set) var window: ReaderScrollPlanner.Window?
    private var heights: [Int: Double] = [:]
    private var siblings: [Int: NSTextView] = [:]
    private var siblingWidth: [Int: CGFloat] = [:]
    private var isSettling = false
    private var isLiveScrolling = false
    private var mountScheduled = false
    private var lastKey: Key?
    private var appliedGeometry = false
    private let observers = Observers()

    /// Removes the notification observers with the controller, from a nonisolated deinit.
    private final class Observers {
        var tokens: [NSObjectProtocol] = []
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }

    private struct Key: Equatable {
        let active: Int
        let height: Int
        let width: Int
    }

    init(scrollView: NSScrollView, textView: NSTextView, planner: ReaderScrollPlanner = .live,
         chapterCount: @escaping () -> Int, render: @escaping (Int) -> NSAttributedString?,
         activated: @escaping (Int) -> Void) {
        self.scrollView = scrollView
        self.textView = textView
        self.planner = planner
        self.chapterCount = chapterCount
        self.render = render
        self.activated = activated
        observe()
    }

    var isEnabled: Bool { activeChapter != nil }
    var mountedChapters: [Int] { window.map { Array($0.chapters) } ?? [] }
    func isMounted(_ chapter: Int) -> Bool { siblings[chapter] != nil }
    func height(of chapter: Int) -> Double? { heights[chapter] }

    private var clipView: NSClipView { scrollView.contentView }

    private func observe() {
        let center = NotificationCenter.default
        clipView.postsBoundsChangedNotifications = true
        observers.tokens.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didScroll() }
        })
        observers.tokens.append(center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scrollView,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLiveScrolling = true }
        })
        observers.tokens.append(center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scrollView,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLiveScrolling = false
                self?.settle()
            }
        })
    }

    // MARK: Lifecycle

    /// A chapter was (re)rendered into the main text view: forget every neighbour, they may be stale.
    func begin(active: Int) {
        dropSiblings()
        heights.removeAll()
        window = nil
        lastKey = nil
        activeChapter = active
        applyInsets(top: 0, bottom: 0)
    }

    func disable() {
        guard activeChapter != nil || appliedGeometry else { return }
        dropSiblings()
        heights.removeAll()
        window = nil
        lastKey = nil
        activeChapter = nil
        applyInsets(top: 0, bottom: 0)
    }

    /// Called after every committed fit of the main text view.
    func refresh(activeHeight: CGFloat, textWidth: CGFloat) {
        guard let active = activeChapter, activeHeight > 0 else { return }
        heights[active] = Double(activeHeight)
        let key = Key(active: active, height: Int(activeHeight.rounded()), width: Int(textWidth.rounded()))
        guard key != lastKey else { applyGeometry(); return }
        if let last = lastKey, last.width != key.width {
            for chapter in siblings.keys { heights[chapter] = nil; siblingWidth[chapter] = nil }
        }
        lastKey = key
        applyGeometry()
        scheduleMount()
    }

    // MARK: Scrolling

    /// Cheap check for every bounds change: only crosses into Rust when the viewport top left the active chapter.
    func didScroll() {
        guard let active = activeChapter, !isSettling, !isLiveScrolling, let height = heights[active] else { return }
        let top = Double(clipView.bounds.origin.y)
        if top < 0 || top >= height { settle() }
    }

    /// Makes the chapter under the viewport top the active one, without moving any text.
    func settle() {
        guard let active = activeChapter, let window, !isSettling,
              canSwap(viewportTop: Double(clipView.bounds.origin.y), active: active),
              let origin = origin(of: active, in: window) else { return }
        let windowOffset = origin + Double(clipView.bounds.origin.y)
        guard let position = try? planner.resolve(window: window, heights: heightsArray(), estimate: estimate,
                                                  windowOffset: windowOffset),
              position.chapter != active, siblings[position.chapter] != nil else { return }
        swapActive(to: position.chapter, offset: CGFloat(position.offset))
    }

    /// The Rust model answers either the active chapter or one on the side the viewport top left it by. Without
    /// a mounted neighbour on that side (a bounce at a book edge, or the top still inside the active chapter)
    /// no swap can follow, so no Rust round trip is made.
    private func canSwap(viewportTop top: Double, active: Int) -> Bool {
        guard let height = heights[active] else { return true }
        if top < 0 { return siblings.keys.contains { $0 < active } }
        if top >= height { return siblings.keys.contains { $0 > active } }
        return false
    }

    /// Follow, TOC and search reach a mounted neighbour without a visible jump.
    @discardableResult
    func activateMounted(_ chapter: Int) -> Bool {
        guard let active = activeChapter, chapter != active, !isSettling, siblings[chapter] != nil,
              let window, let from = origin(of: active, in: window), let to = origin(of: chapter, in: window)
        else { return false }
        swapActive(to: chapter, offset: CGFloat(from - to) + clipView.bounds.origin.y)
        return true
    }

    // MARK: Window

    private var estimate: Double { max(Double(clipView.bounds.height) * 3, 1500) }

    private func heightsArray() -> [Double?] { (0..<chapterCount()).map { heights[$0] } }

    private func origin(of chapter: Int, in window: ReaderScrollPlanner.Window) -> Double? {
        try? planner.windowOffset(window: window, heights: heightsArray(), estimate: estimate,
                                  position: .init(chapter: chapter, offset: 0))
    }

    private func scheduleMount() {
        guard !mountScheduled else { return }
        mountScheduled = true
        // Neighbours are rendered after the active chapter is on screen, never before the first paint.
        DispatchQueue.main.async { [weak self] in self?.mount() }
    }

    private func mount() {
        mountScheduled = false
        guard let active = activeChapter else { return }
        let count = chapterCount()
        guard count > 1, let activeHeight = heights[active] else { return }
        let position = ReaderScrollPlanner.Position(
            chapter: active, offset: min(max(Double(clipView.bounds.origin.y), 0), activeHeight))
        guard let planned = try? planner.planWindow(
            chapterCount: count, position: position, heights: heightsArray(), estimate: estimate,
            viewport: Double(clipView.bounds.height)) else { return }
        window = planned
        for chapter in Array(siblings.keys) where !planned.contains(chapter) || chapter == active {
            siblings[chapter]?.removeFromSuperview()
            siblings[chapter] = nil
            siblingWidth[chapter] = nil
        }
        for chapter in planned.chapters where chapter != active { mountSibling(chapter) }
        applyGeometry()
    }

    private func mountSibling(_ chapter: Int) {
        let view: NSTextView
        if let existing = siblings[chapter] {
            view = existing
        } else {
            guard let text = render(chapter), text.length > 0 else { return }
            // An explicit TextKit 1 stack, like the main view, so measuring never downgrades a TextKit 2 view.
            let storage = NSTextStorage()
            let layoutManager = NSLayoutManager()
            storage.addLayoutManager(layoutManager)
            let container = NSTextContainer(size: NSSize(width: max(textView.bounds.width, 1),
                                                         height: .greatestFiniteMagnitude))
            layoutManager.addTextContainer(container)
            view = NSTextView(frame: .zero, textContainer: container)
            view.isEditable = false
            view.isSelectable = false
            view.drawsBackground = false
            view.textContainerInset = textView.textContainerInset
            view.textContainer?.lineFragmentPadding = textView.textContainer?.lineFragmentPadding ?? 5
            view.textStorage?.setAttributedString(text)
            clipView.addSubview(view)
            siblings[chapter] = view
        }
        let width = textView.bounds.width
        guard width > 1, siblingWidth[chapter] != width,
              let container = view.textContainer, let manager = view.layoutManager else { return }
        container.widthTracksTextView = false
        container.containerSize = NSSize(width: max(1, width - view.textContainerInset.width * 2),
                                         height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        // Same extent rule as `MacReaderTextLayout.fit`, so a chapter measures alike as neighbour and as active.
        let used = manager.usedRect(for: container)
        heights[chapter] = Double(max(clipView.bounds.height, ceil(used.maxY + view.textContainerInset.height)))
        siblingWidth[chapter] = width
    }

    private func applyGeometry() {
        guard let active = activeChapter, let activeHeight = heights[active] else { return }
        let x = textView.frame.minX
        let width = textView.bounds.width
        guard let window else { applyInsets(top: 0, bottom: 0); return }
        var cursor: CGFloat = 0
        for chapter in stride(from: active - 1, through: window.first, by: -1) {
            guard let view = siblings[chapter], let height = heights[chapter] else { break }
            cursor -= CGFloat(height)
            view.frame = NSRect(x: x, y: cursor, width: width, height: CGFloat(height))
        }
        let above = -cursor
        var below: CGFloat = 0
        cursor = CGFloat(activeHeight)
        if active < window.last {
            for chapter in (active + 1)...window.last {
                guard let view = siblings[chapter], let height = heights[chapter] else { break }
                view.frame = NSRect(x: x, y: cursor, width: width, height: CGFloat(height))
                cursor += CGFloat(height)
                below += CGFloat(height)
            }
        }
        applyInsets(top: above, bottom: below)
    }

    private func applyInsets(top: CGFloat, bottom: CGFloat) {
        appliedGeometry = top != 0 || bottom != 0
        scrollView.automaticallyAdjustsContentInsets = false
        let current = scrollView.contentInsets
        guard current.top != top || current.bottom != bottom else { return }
        // Reserving scroll range must never move the text: AppKit may re-pin the clip view to the new inset (to
        // `-top`), which would make a neighbour the viewport top and swap the active chapter back and forth.
        let origin = clipView.bounds.origin
        let wasSettling = isSettling
        isSettling = true
        defer { isSettling = wasSettling }
        scrollView.contentInsets = NSEdgeInsets(top: top, left: current.left, bottom: bottom, right: current.right)
        if clipView.bounds.origin != origin {
            clipView.scroll(to: origin)
            scrollView.reflectScrolledClipView(clipView)
        }
    }

    private func dropSiblings() {
        for view in siblings.values { view.removeFromSuperview() }
        siblings.removeAll()
        siblingWidth.removeAll()
    }

    /// The incoming sibling's text becomes the main text and the outgoing text takes its view,
    /// then the offset is corrected for the new origin in the same transaction.
    private func swapActive(to chapter: Int, offset: CGFloat) {
        guard let old = activeChapter, let incoming = siblings[chapter],
              let incomingText = incoming.textStorage.map({ NSAttributedString(attributedString: $0) }),
              let outgoing = textView.textStorage.map({ NSAttributedString(attributedString: $0) }) else { return }
        isSettling = true
        defer { isSettling = false }
        incoming.textStorage?.setAttributedString(outgoing)
        siblings[old] = incoming
        siblings[chapter] = nil
        textView.textStorage?.setAttributedString(incomingText)
        activeChapter = chapter
        lastKey = nil
        activated(chapter)
        scrollView.layoutSubtreeIfNeeded()
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: offset))
        scrollView.reflectScrolledClipView(clipView)
        scheduleMount()
    }
}
#endif
