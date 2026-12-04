#if os(iOS)
import UIKit

enum ReaderTapAction: Equatable {
    case toggleChrome
    case turnPage(forward: Bool)
    case scrollScreen(forward: Bool)
    case none

    static func resolve(point: CGPoint, in bounds: CGRect, isPaginated: Bool,
                        scrollsScreenOnEdgeTap: Bool = false) -> ReaderTapAction {
        guard bounds.contains(point) else { return .none }
        // Reader controls use the familiar three vertical zones: a middle
        // column toggles chrome anywhere along the readable page, while the
        // left and right columns turn pages in paginated mode. Depending on
        // y made a tap in the visual middle near the top or bottom turn pages
        // unexpectedly.
        let middleColumn = bounds.insetBy(dx: bounds.width / 3, dy: 0)
        if middleColumn.contains(point) {
            return .toggleChrome
        }
        if isPaginated { return .turnPage(forward: point.x >= bounds.midX) }
        // A paginated chapter that fell back to scrolling (a fragment taller than a page) still answers the edge
        // columns: a screen of scrolling takes the place of the page turn instead of silently doing nothing.
        return scrollsScreenOnEdgeTap ? .scrollScreen(forward: point.x >= bounds.midX) : .none
    }

    /// Edge taps scroll a screen in the per-chapter scroll and in a paginated chapter that fell back to scrolling.
    static func scrollsScreenOnEdgeTap(layout: ReaderLayout, isScrollingFallback: Bool) -> Bool {
        isScrollingFallback || layout.turnsScreensOnEdgeTap
    }
}

/// Arbitrates a horizontal drag against the vertical content scroll of the scrolling layouts. A drag that starts
/// sideways is a page turn (the neighbouring chapter) and must not also scroll the content; a drag that starts
/// vertically stays a scroll and never turns a page.
enum ReaderSideSwipe {
    /// The drag is steep enough to be read as sideways when it begins.
    static func beginsAsPageTurn(velocity: CGPoint) -> Bool {
        abs(velocity.x) > abs(velocity.y) && abs(velocity.x) > 20
    }

    /// A finished sideways drag turns the page forward (finger moved left) or back; nil when it was a scroll or a nudge.
    static func forward(translation: CGPoint) -> Bool? {
        guard abs(translation.x) > 56, abs(translation.x) > abs(translation.y) * 2 else { return nil }
        return translation.x < 0
    }
}

enum ReaderLoadingLayoutMetrics {
    static let coverAspectRatio: CGFloat = 1.5
    static let preferredCoverWidthFraction: CGFloat = 0.42
    static let maximumCoverWidthFraction: CGFloat = 0.60
    static let maximumCoverHeightFraction: CGFloat = 0.42
    static let minimumVerticalMargin: CGFloat = 24
    static let preferredTopSpacing: CGFloat = 48
}

struct ReaderViewportConfiguration: Equatable {
    let allowsVerticalScrolling: Bool
    let allowsChapterSwipes: Bool
    let usesPaginatedTextHeight: Bool
    let showsPageIndicator: Bool
    let usesScreenEdges: Bool
    /// Scrolling layouts lock the drag to one axis so a sideways swipe is never also a vertical scroll.
    let locksScrollDirection: Bool

    static func resolve(
        layout: ReaderLayout,
        chromeHidden: Bool,
        showsPageNumbers: Bool
    ) -> ReaderViewportConfiguration {
        let paginated = layout == .paginated
        return ReaderViewportConfiguration(
            allowsVerticalScrolling: !paginated,
            allowsChapterSwipes: !paginated,
            usesPaginatedTextHeight: paginated,
            // The indicator owns a reserved strip below the text, so it stays when the chrome hides.
            showsPageIndicator: paginated && showsPageNumbers,
            // Immersive mode removes reader chrome, not the system safe
            // area. Keeping text inside it prevents content from extending
            // under the status bar or home indicator during a reflow.
            usesScreenEdges: false,
            locksScrollDirection: !paginated
        )
    }
}

enum ReaderTextViewFactory {
    /// The reader intentionally uses NSLayoutManager for pagination, glyph
    /// positions, and page-boundary calculations. Build it with TextKit 1 so
    /// those accesses do not force UIKit to switch a TextKit 2 view at runtime.
    static func make() -> UITextView {
        let storage = NSTextStorage()
        let layoutManager = ReaderPlaybackLayoutManager()
        let textContainer = NSTextContainer(size: .zero)
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(textContainer)
        let textView = ReaderSelectionTextView(frame: .zero, textContainer: textContainer)
        layoutManager.hostTextView = textView
        return textView
    }
}

#endif
