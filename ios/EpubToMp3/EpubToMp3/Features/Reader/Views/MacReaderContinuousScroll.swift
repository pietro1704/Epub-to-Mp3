#if os(macOS)
import AppKit

typealias MacReaderContinuousScroll = ReaderContinuousScroll

extension ReaderContinuousScroll {
    convenience init(scrollView: NSScrollView, textView: NSTextView, planner: ReaderScrollPlanner = .live,
                     chapterCount: @escaping () -> Int, render: @escaping (Int) -> NSAttributedString?,
                     activated: @escaping (Int) -> Void) {
        let surface = ReaderScrollSurface(scrollView: scrollView, textView: textView)
        self.init(surface: surface, planner: planner, chapterCount: chapterCount, render: render,
                  activated: activated)
        surface.observe(self)
    }
}

/// The AppKit views behind `ReaderContinuousScroll`: neighbours are subviews of the clip view and the text
/// view keeps the active chapter at document origin.
@MainActor
struct ReaderScrollSurface {
    typealias TextView = NSTextView

    let scrollView: NSScrollView
    let textView: NSTextView
    private let observers = Observers()

    /// Removes the notification observers with the controller, from a nonisolated deinit.
    private final class Observers {
        var tokens: [NSObjectProtocol] = []
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }

    private var clipView: NSClipView { scrollView.contentView }

    func observe(_ controller: ReaderContinuousScroll) {
        let center = NotificationCenter.default
        clipView.postsBoundsChangedNotifications = true
        observers.tokens.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.didScroll() }
        })
        observers.tokens.append(center.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification, object: scrollView,
            queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.isLiveScrolling = true }
        })
        observers.tokens.append(center.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification, object: scrollView,
            queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated {
                controller?.isLiveScrolling = false
                controller?.settle()
            }
        })
    }

    var offsetY: CGFloat { clipView.bounds.origin.y }
    var viewportHeight: CGFloat { clipView.bounds.height }
    var textFrame: CGRect { CGRect(origin: textView.frame.origin, size: textView.bounds.size) }
    /// Live scrolls are reported by notifications instead.
    var isMomentumScrolling: Bool { false }
    var mainText: NSAttributedString {
        get { text(of: textView) }
        nonmutating set { setText(newValue, of: textView) }
    }

    func text(of view: NSTextView) -> NSAttributedString {
        view.textStorage.map { NSAttributedString(attributedString: $0) } ?? NSAttributedString()
    }

    func setText(_ text: NSAttributedString, of view: NSTextView) { view.textStorage?.setAttributedString(text) }

    func addNeighbour(_ text: NSAttributedString) -> NSTextView {
        // An explicit TextKit 1 stack, like the main view, so measuring never downgrades a TextKit 2 view.
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: max(textView.bounds.width, 1),
                                                     height: .greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        let view = NSTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.textContainerInset = textView.textContainerInset
        view.textContainer?.lineFragmentPadding = textView.textContainer?.lineFragmentPadding ?? 5
        view.textStorage?.setAttributedString(text)
        clipView.addSubview(view)
        return view
    }

    func measure(_ view: NSTextView, width: CGFloat) -> Double? {
        guard let container = view.textContainer, let manager = view.layoutManager else { return nil }
        container.widthTracksTextView = false
        container.containerSize = NSSize(width: max(1, width - view.textContainerInset.width * 2),
                                         height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        // Same extent rule as `MacReaderTextLayout.fit`, so a chapter measures alike as neighbour and as active.
        let used = manager.usedRect(for: container)
        return Double(max(clipView.bounds.height, ceil(used.maxY + view.textContainerInset.height)))
    }

    func lineTop(of view: NSTextView, characterAt index: Int) -> CGFloat {
        guard let manager = view.layoutManager else { return 0 }
        let glyph = manager.glyphIndexForCharacter(at: index)
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerInset.height
    }

    func setInsets(top: CGFloat, bottom: CGFloat) {
        scrollView.automaticallyAdjustsContentInsets = false
        let current = scrollView.contentInsets
        guard current.top != top || current.bottom != bottom else { return }
        // Reserving scroll range must never move the text: AppKit may re-pin the clip view to the new inset (to
        // `-top`), which would make a neighbour the viewport top.
        let origin = clipView.bounds.origin
        scrollView.contentInsets = NSEdgeInsets(top: top, left: current.left, bottom: bottom, right: current.right)
        if clipView.bounds.origin != origin {
            clipView.scroll(to: origin)
            scrollView.reflectScrolledClipView(clipView)
        }
    }

    func scroll(toY y: CGFloat) {
        scrollView.layoutSubtreeIfNeeded()
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clipView)
    }

    func withoutAnimation(_ body: () -> Void) { body() }
}
#endif
