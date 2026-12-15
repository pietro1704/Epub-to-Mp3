#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Whole-book scrolling, shared by every Apple client. The main reader text view always holds the *active*
/// chapter at content origin, so every existing offset, anchor, highlight and
/// follow path keeps working unchanged. Neighbouring chapters live in plain
/// sibling text views above (negative content y, backed by a top inset)
/// and below (a bottom inset). Which chapters stay mounted, and which
/// chapter the viewport top belongs to, is decided by the shared Rust model
/// through `ReaderScrollPlanner`; this type mounts and swaps them, and the per-platform
/// `ReaderScrollSurface` measures and positions the views.
///
/// The active chapter changes only at a safe moment: while the finger is
/// down, or when a deceleration ends. Changing it never moves the text on
/// screen because the swap and the offset correction are one transaction.
@MainActor
final class ReaderContinuousScroll {
    private let surface: ReaderScrollSurface
    private var topOverlap: () -> CGFloat = { 0 }

    func clearing(_ overlap: @escaping () -> CGFloat) -> Self {
        topOverlap = overlap
        return self
    }
    private let planner: ReaderScrollPlanner
    private let chapterCount: () -> Int
    private let render: (Int) -> NSAttributedString?
    /// Bookkeeping for the new active chapter; must re-measure the main text view.
    private let activated: (Int) -> Void

    private(set) var activeChapter: Int?
    private(set) var window: ReaderScrollPlanner.Window?
    private var heights: [Int: Double] = [:]
    private var siblings: [Int: ReaderScrollSurface.TextView] = [:]
    private var siblingWidth: [Int: CGFloat] = [:]
    private var isSettling = false
    /// Set while a platform scroll gesture owns the offset and ends with its own `settle()`.
    var isLiveScrolling = false
    private var mountScheduled = false
    private var lastKey: Key?
    private var appliedGeometry = false

    private struct Key: Equatable {
        let active: Int
        let height: Int
        let width: Int
    }

    init(surface: ReaderScrollSurface, planner: ReaderScrollPlanner = .live,
         chapterCount: @escaping () -> Int, render: @escaping (Int) -> NSAttributedString?,
         activated: @escaping (Int) -> Void) {
        self.surface = surface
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
        guard let active = activeChapter, !isSettling, !isLiveScrolling, !surface.isMomentumScrolling,
              let height = heights[active] else { return }
        let top = firstVisibleOffset
        if top < 0 || top >= height { settle() }
    }

    /// The offset of the first line not covered by the top bar.
    private var firstVisibleOffset: Double { Double(surface.offsetY + topOverlap()) }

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
        swapActive(to: chapter, offset: CGFloat(from - to) + surface.offsetY)
        return true
    }

    /// Whether the spoken character of a mounted neighbour is already on screen, decided by the shared
    /// follow rule. nil when `chapter` is not a mounted neighbour (the active chapter has its own check),
    /// so the caller keeps its existing behaviour. `false` means the reader should move to the narration.
    func neighbourSpokenLineIsVisible(chapter: Int, characterOffset offsetIn: (String) -> Int,
                                      userScrolledRecently: Bool = false) -> Bool? {
        guard let active = activeChapter, chapter != active, let view = siblings[chapter], let window,
              window.contains(chapter), let origin = origin(of: active, in: window) else { return nil }
        let text = surface.text(of: view)
        guard text.length > 0 else { return nil }
        let line = surface.lineTop(of: view, characterAt: min(max(offsetIn(text.string), 0), text.length - 1))
        let action = try? planner.follow(
            chapterCount: chapterCount(), window: window, heights: heightsArray(), estimate: estimate,
            viewport: Double(surface.viewportHeight),
            windowOffset: origin + Double(surface.offsetY),
            playing: .init(chapter: chapter, offset: Double(line)), userScrolledRecently: userScrolledRecently)
        guard let action else { return nil }
        return action == .hold
    }

    // MARK: Window

    private var estimate: Double { max(Double(surface.viewportHeight) * 3, 1500) }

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
            chapter: active, offset: min(max(Double(surface.offsetY), 0), activeHeight))
        guard let planned = try? planner.planWindow(
            chapterCount: count, position: position, heights: heightsArray(), estimate: estimate,
            viewport: Double(surface.viewportHeight)) else { return }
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
        let view: ReaderScrollSurface.TextView
        if let existing = siblings[chapter] {
            view = existing
        } else {
            guard let text = render(chapter), text.length > 0 else { return }
            view = surface.addNeighbour(text)
            siblings[chapter] = view
        }
        let width = surface.textFrame.width
        guard width > 1, siblingWidth[chapter] != width, let height = surface.measure(view, width: width) else { return }
        heights[chapter] = height
        siblingWidth[chapter] = width
    }

    private func applyGeometry() {
        guard let active = activeChapter, let activeHeight = heights[active] else { return }
        let x = surface.textFrame.minX
        let width = surface.textFrame.width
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
        // Reserving scroll range reports a scroll of its own, which must not swap the active chapter back and forth.
        let wasSettling = isSettling
        isSettling = true
        defer { isSettling = wasSettling }
        surface.setInsets(top: top, bottom: bottom)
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
        surface.withoutAnimation {
            let incomingText = surface.text(of: incoming)
            surface.setText(surface.mainText, of: incoming)
            siblings[old] = incoming
            siblings[chapter] = nil
            surface.mainText = incomingText
            activeChapter = chapter
            lastKey = nil
            activated(chapter)
            surface.scroll(toY: offset)
        }
        scheduleMount()
    }
}
#if os(iOS)
extension ReaderContinuousScroll {
    convenience init(scrollView: UIScrollView, textView: UITextView, planner: ReaderScrollPlanner = .live,
                     chapterCount: @escaping () -> Int, render: @escaping (Int) -> NSAttributedString?,
                     activated: @escaping (Int) -> Void) {
        self.init(surface: ReaderScrollSurface(scrollView: scrollView, textView: textView), planner: planner,
                  chapterCount: chapterCount, render: render, activated: activated)
    }
}

/// The UIKit views behind `ReaderContinuousScroll`.
@MainActor
struct ReaderScrollSurface {
    typealias TextView = UITextView

    let scrollView: UIScrollView
    let textView: UITextView

    var offsetY: CGFloat { scrollView.contentOffset.y }
    var viewportHeight: CGFloat { scrollView.bounds.height }
    var textFrame: CGRect { CGRect(origin: textView.frame.origin, size: textView.bounds.size) }
    var isMomentumScrolling: Bool { scrollView.isDecelerating }
    var mainText: NSAttributedString {
        get { textView.attributedText }
        nonmutating set { textView.attributedText = newValue }
    }

    func text(of view: UITextView) -> NSAttributedString { view.attributedText }
    func setText(_ text: NSAttributedString, of view: UITextView) { view.attributedText = text }

    func addNeighbour(_ text: NSAttributedString) -> UITextView {
        // An explicit TextKit 1 stack, like the main view, so measuring never downgrades a TextKit 2 view.
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: max(textView.bounds.width, 1),
                                                     height: .greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        let view = UITextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = false
        view.isScrollEnabled = false
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = textView.textContainerInset
        view.textContainer.lineFragmentPadding = textView.textContainer.lineFragmentPadding
        view.attributedText = text
        scrollView.addSubview(view)
        return view
    }

    func measure(_ view: UITextView, width: CGFloat) -> Double? {
        let horizontal = view.textContainerInset.left + view.textContainerInset.right
        let vertical = view.textContainerInset.top + view.textContainerInset.bottom
        view.textContainer.size = CGSize(width: width - horizontal, height: .greatestFiniteMagnitude)
        view.layoutManager.ensureLayout(for: view.textContainer)
        return Double(ceil(view.layoutManager.usedRect(for: view.textContainer).height) + vertical)
    }

    func lineTop(of view: UITextView, characterAt index: Int) -> CGFloat {
        let glyph = view.layoutManager.glyphIndexForCharacter(at: index)
        return view.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
            + view.textContainerInset.top
    }

    func setInsets(top: CGFloat, bottom: CGFloat) {
        guard scrollView.contentInset.top != top || scrollView.contentInset.bottom != bottom else { return }
        scrollView.contentInset.top = top
        scrollView.contentInset.bottom = bottom
    }

    func scroll(toY y: CGFloat) {
        scrollView.layoutIfNeeded()
        scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: y)
    }

    func withoutAnimation(_ body: () -> Void) { UIView.performWithoutAnimation(body) }
}
#endif
