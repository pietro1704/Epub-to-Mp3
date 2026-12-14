#if os(iOS)
import UIKit

/// Whole-book scrolling. The main reader text view always holds the *active*
/// chapter at content origin, so every existing offset, anchor, highlight and
/// follow path keeps working unchanged. Neighbouring chapters live in plain
/// sibling text views above (negative content y, backed by `contentInset.top`)
/// and below (`contentInset.bottom`). Which chapters stay mounted, and which
/// chapter the viewport top belongs to, is decided by the shared Rust model
/// through `ReaderScrollPlanner`; this type only measures and positions views.
///
/// The active chapter changes only at a safe moment: while the finger is
/// down, or when a deceleration ends. Changing it never moves the text on
/// screen because the swap and the offset correction are one transaction.
@MainActor
final class ReaderContinuousScroll {
    private let scrollView: UIScrollView
    private var topOverlap: () -> CGFloat = { 0 }

    func clearing(_ overlap: @escaping () -> CGFloat) -> Self {
        topOverlap = overlap
        return self
    }
    private let textView: UITextView
    private let planner: ReaderScrollPlanner
    private let chapterCount: () -> Int
    private let render: (Int) -> NSAttributedString?
    /// Bookkeeping for the new active chapter; must re-measure the main text view.
    private let activated: (Int) -> Void

    private(set) var activeChapter: Int?
    private(set) var window: ReaderScrollPlanner.Window?
    private var heights: [Int: Double] = [:]
    private var siblings: [Int: UITextView] = [:]
    private var siblingWidth: [Int: CGFloat] = [:]
    private var isSettling = false
    private var mountScheduled = false
    private var lastKey: Key?
    private var appliedGeometry = false

    private struct Key: Equatable {
        let active: Int
        let height: Int
        let width: Int
    }

    init(scrollView: UIScrollView, textView: UITextView, planner: ReaderScrollPlanner = .live,
         chapterCount: @escaping () -> Int, render: @escaping (Int) -> NSAttributedString?,
         activated: @escaping (Int) -> Void) {
        self.scrollView = scrollView
        self.textView = textView
        self.planner = planner
        self.chapterCount = chapterCount
        self.render = render
        self.activated = activated
    }

    var isEnabled: Bool { activeChapter != nil }
    var mountedChapters: [Int] { window.map { Array($0.chapters) } ?? [] }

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

    /// Called after every committed layout of the main text view.
    func refresh(activeHeight: CGFloat, textWidth: CGFloat) {
        guard let active = activeChapter, activeHeight > 0 else { return }
        heights[active] = Double(activeHeight)
        let key = Key(active: active, height: Int(activeHeight.rounded()), width: Int(textWidth.rounded()))
        // The viewport may have reset the insets even when the chapter itself did not change.
        guard key != lastKey else { applyGeometry(); return }
        if let last = lastKey, last.width != key.width {
            // A new text width reflows every neighbour; they are re-measured by the next mount.
            for chapter in siblings.keys { heights[chapter] = nil; siblingWidth[chapter] = nil }
        }
        lastKey = key
        applyGeometry()
        scheduleMount()
    }

    func isMounted(_ chapter: Int) -> Bool { siblings[chapter] != nil }
    func height(of chapter: Int) -> Double? { heights[chapter] }

    // MARK: Scrolling

    /// Cheap check for every scroll tick: only crosses into Rust when the viewport top left the active chapter.
    func didScroll() {
        guard activeChapter != nil, !isSettling, !scrollView.isDecelerating,
              let active = activeChapter, let height = heights[active] else { return }
        let top = firstVisibleOffset
        if top < 0 || top >= height { settle() }
    }

    /// The offset of the first line not covered by the top bar.
    private var firstVisibleOffset: Double { Double(scrollView.contentOffset.y + topOverlap()) }

    /// Makes the chapter under the viewport top the active one, without moving any text.
    func settle() {
        guard let active = activeChapter, let window, !isSettling,
              canSwap(viewportTop: firstVisibleOffset, active: active),
              let origin = origin(of: active, in: window) else { return }
        let windowOffset = origin + firstVisibleOffset
        guard let position = try? planner.resolve(window: window, heights: heightsArray(), estimate: estimate,
                                                  windowOffset: windowOffset),
              position.chapter != active, siblings[position.chapter] != nil else { return }
        swapActive(to: position.chapter, offset: CGFloat(position.offset) - topOverlap())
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
        swapActive(to: chapter, offset: CGFloat(from - to) + scrollView.contentOffset.y)
        return true
    }

    /// Whether the spoken character of a mounted neighbour is already on screen, decided by the shared
    /// follow rule. nil when `chapter` is not a mounted neighbour (the active chapter has its own check),
    /// so the caller keeps its existing behaviour. `false` means the reader should move to the narration.
    func neighbourSpokenLineIsVisible(chapter: Int, characterOffset offsetIn: (String) -> Int,
                                      userScrolledRecently: Bool = false) -> Bool? {
        guard let active = activeChapter, chapter != active, let view = siblings[chapter], let window,
              window.contains(chapter), let origin = origin(of: active, in: window),
              view.textStorage.length > 0 else { return nil }
        let characterOffset = min(max(offsetIn(view.text), 0), view.textStorage.length - 1)
        let manager = view.layoutManager
        let line: CGFloat
        let glyph = manager.glyphIndexForCharacter(at: characterOffset)
        line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerInset.top
        let action = try? planner.follow(
            chapterCount: chapterCount(), window: window, heights: heightsArray(), estimate: estimate,
            viewport: Double(scrollView.bounds.height),
            windowOffset: origin + Double(scrollView.contentOffset.y),
            playing: .init(chapter: chapter, offset: Double(line)), userScrolledRecently: userScrolledRecently)
        guard let action else { return nil }
        return action == .hold
    }

    // MARK: Window

    private var estimate: Double { max(Double(scrollView.bounds.height) * 3, 1500) }

    private func heightsArray() -> [Double?] {
        (0..<chapterCount()).map { heights[$0] }
    }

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
            chapter: active, offset: min(max(Double(scrollView.contentOffset.y), 0), activeHeight))
        guard let planned = try? planner.planWindow(
            chapterCount: count, position: position, heights: heightsArray(), estimate: estimate,
            viewport: Double(scrollView.bounds.height)) else { return }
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
        let view: UITextView
        if let existing = siblings[chapter] {
            view = existing
        } else {
            guard let text = render(chapter), text.length > 0 else { return }
            // An explicit TextKit 1 stack, like the main view, so measuring never downgrades a TextKit 2 view.
            let storage = NSTextStorage()
            let layoutManager = NSLayoutManager()
            storage.addLayoutManager(layoutManager)
            let container = NSTextContainer(size: CGSize(width: max(textView.bounds.width, 1), height: .greatestFiniteMagnitude))
            layoutManager.addTextContainer(container)
            view = UITextView(frame: .zero, textContainer: container)
            view.isEditable = false
            view.isSelectable = false
            view.isScrollEnabled = false
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            view.textContainerInset = textView.textContainerInset
            view.textContainer.lineFragmentPadding = textView.textContainer.lineFragmentPadding
            view.attributedText = text
            scrollView.addSubview(view)
            siblings[chapter] = view
        }
        let width = textView.bounds.width
        guard width > 1, siblingWidth[chapter] != width else { return }
        let horizontal = view.textContainerInset.left + view.textContainerInset.right
        let vertical = view.textContainerInset.top + view.textContainerInset.bottom
        view.textContainer.size = CGSize(width: width - horizontal, height: .greatestFiniteMagnitude)
        view.layoutManager.ensureLayout(for: view.textContainer)
        heights[chapter] = Double(ceil(view.layoutManager.usedRect(for: view.textContainer).height) + vertical)
        siblingWidth[chapter] = width
    }

    private func applyGeometry() {
        guard let active = activeChapter, let activeHeight = heights[active] else { return }
        let x = textView.frame.minX
        let width = textView.bounds.width
        if let window {
            var cursor: CGFloat = 0
            for chapter in stride(from: active - 1, through: window.first, by: -1) {
                guard let view = siblings[chapter], let height = heights[chapter] else { break }
                cursor -= CGFloat(height)
                view.frame = CGRect(x: x, y: cursor, width: width, height: CGFloat(height))
            }
            let above = -cursor
            var below: CGFloat = 0
            cursor = CGFloat(activeHeight)
            if active < window.last {
                for chapter in (active + 1)...window.last {
                    guard let view = siblings[chapter], let height = heights[chapter] else { break }
                    view.frame = CGRect(x: x, y: cursor, width: width, height: CGFloat(height))
                    cursor += CGFloat(height)
                    below += CGFloat(height)
                }
            }
            applyInsets(top: above, bottom: below)
        } else {
            applyInsets(top: 0, bottom: 0)
        }
    }

    private func applyInsets(top: CGFloat, bottom: CGFloat) {
        appliedGeometry = top != 0 || bottom != 0
        // The first chapter has nothing above it, yet its start still has to clear the top bar.
        let top = max(top, topOverlap())
        guard scrollView.contentInset.top != top || scrollView.contentInset.bottom != bottom else { return }
        scrollView.contentInset.top = top
        scrollView.contentInset.bottom = bottom
    }

    private func dropSiblings() {
        for view in siblings.values { view.removeFromSuperview() }
        siblings.removeAll()
        siblingWidth.removeAll()
    }

    /// The incoming sibling's text becomes the main text and the outgoing text takes its view,
    /// then the offset is corrected for the new origin in the same transaction.
    private func swapActive(to chapter: Int, offset: CGFloat) {
        guard let old = activeChapter, let incoming = siblings[chapter] else { return }
        isSettling = true
        defer { isSettling = false }
        UIView.performWithoutAnimation {
            let incomingText = incoming.attributedText
            incoming.attributedText = textView.attributedText
            siblings[old] = incoming
            siblings[chapter] = nil
            textView.attributedText = incomingText
            activeChapter = chapter
            lastKey = nil
            activated(chapter)
            scrollView.layoutIfNeeded()
            scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: offset)
        }
        scheduleMount()
    }
}
#endif
