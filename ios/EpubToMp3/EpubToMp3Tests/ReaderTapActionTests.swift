import XCTest
@testable import EpubToMp3

#if os(iOS)
final class ReaderTapActionTests: XCTestCase {
    private let readerBounds = CGRect(x: 0, y: 0, width: 390, height: 760)

    func testReaderNavigationIsBlockedUntilLoadingOverlayIsGone() {
        XCTAssertFalse(
            BookOpenScreenController.allowsReaderNavigation(
                isDeferringReaderGestures: true,
                isLoadingOverlayHidden: false
            )
        )
        XCTAssertFalse(
            BookOpenScreenController.allowsReaderNavigation(
                isDeferringReaderGestures: false,
                isLoadingOverlayHidden: false
            )
        )
        XCTAssertTrue(
            BookOpenScreenController.allowsReaderNavigation(
                isDeferringReaderGestures: false,
                isLoadingOverlayHidden: true
            )
        )
    }

    /// A paginated book whose chapter fell back to scrolling (a fragment taller than a page) must never leave the
    /// edge columns dead: left/right taps scroll a screen. A reader that chose scrolling keeps its edges inert.
    func testEdgeTapsInAChapterThatFellBackFromPaginatedScrollAScreen() {
        let left = CGPoint(x: 20, y: 380), right = CGPoint(x: 370, y: 380)
        XCTAssertEqual(ReaderTapAction.resolve(point: left, in: readerBounds, isPaginated: false,
                                               scrollsScreenOnEdgeTap: true), .scrollScreen(forward: false))
        XCTAssertEqual(ReaderTapAction.resolve(point: right, in: readerBounds, isPaginated: false,
                                               scrollsScreenOnEdgeTap: true), .scrollScreen(forward: true))
        XCTAssertEqual(ReaderTapAction.resolve(point: CGPoint(x: 195, y: 380), in: readerBounds, isPaginated: false,
                                               scrollsScreenOnEdgeTap: true), .toggleChrome)
        XCTAssertEqual(ReaderTapAction.resolve(point: left, in: readerBounds, isPaginated: false), .none)
        XCTAssertEqual(ReaderTapAction.resolve(point: left, in: readerBounds, isPaginated: true,
                                               scrollsScreenOnEdgeTap: true), .turnPage(forward: false))
    }

    func testCenterTapAlwaysTogglesReaderChrome() {
        for y in [20, 380, 740] {
            XCTAssertEqual(
                ReaderTapAction.resolve(
                    point: CGPoint(x: 195, y: CGFloat(y)),
                    in: readerBounds,
                    isPaginated: true
                ),
                .toggleChrome,
                "The middle reading column must toggle chrome at every vertical position."
            )
        }
    }

    func testSideTapsTurnOnlyPaginatedPages() {
        XCTAssertEqual(
            ReaderTapAction.resolve(
                point: CGPoint(x: 20, y: 380),
                in: readerBounds,
                isPaginated: true
            ),
            .turnPage(forward: false)
        )
        XCTAssertEqual(
            ReaderTapAction.resolve(
                point: CGPoint(x: 370, y: 380),
                in: readerBounds,
                isPaginated: true
            ),
            .turnPage(forward: true)
        )
        XCTAssertEqual(
            ReaderTapAction.resolve(
                point: CGPoint(x: 20, y: 380),
                in: readerBounds,
                isPaginated: false
            ),
            .none
        )
    }

    /// READER-CHAPTERED-SCROLL-PAGE-TURN-20261203: in the per-chapter scroll, an edge tap turns the "page" (a screen
    /// of scrolling) instead of being swallowed as inert content; the continuous scroll keeps its edges inert.
    func testChapterScrollEdgeTapsScrollAScreenButContinuousScrollStaysInert() {
        let left = CGPoint(x: 20, y: 380), right = CGPoint(x: 370, y: 380)
        func resolve(_ layout: ReaderLayout, _ point: CGPoint) -> ReaderTapAction {
            ReaderTapAction.resolve(
                point: point, in: readerBounds, isPaginated: layout == .paginated,
                scrollsScreenOnEdgeTap: ReaderTapAction.scrollsScreenOnEdgeTap(layout: layout, isScrollingFallback: false))
        }
        XCTAssertEqual(resolve(.chapterScrolling, left), .scrollScreen(forward: false))
        XCTAssertEqual(resolve(.chapterScrolling, right), .scrollScreen(forward: true))
        XCTAssertEqual(resolve(.chapterScrolling, CGPoint(x: 195, y: 380)), .toggleChrome)
        XCTAssertEqual(resolve(.scrolling, left), .none)
        XCTAssertEqual(resolve(.paginated, right), .turnPage(forward: true))
        XCTAssertTrue(ReaderTapAction.scrollsScreenOnEdgeTap(layout: .scrolling, isScrollingFallback: true))
    }

    /// A sideways drag turns the page and a vertical drag scrolls; neither is read as the other.
    func testSideSwipeIsDistinguishedFromAVerticalContentScroll() {
        XCTAssertTrue(ReaderSideSwipe.beginsAsPageTurn(velocity: CGPoint(x: -400, y: 60)))
        XCTAssertFalse(ReaderSideSwipe.beginsAsPageTurn(velocity: CGPoint(x: -60, y: 400)))
        XCTAssertFalse(ReaderSideSwipe.beginsAsPageTurn(velocity: CGPoint(x: 10, y: 2)))
        XCTAssertEqual(ReaderSideSwipe.forward(translation: CGPoint(x: -120, y: 10)), true)
        XCTAssertEqual(ReaderSideSwipe.forward(translation: CGPoint(x: 120, y: -10)), false)
        XCTAssertNil(ReaderSideSwipe.forward(translation: CGPoint(x: -120, y: 90)), "A diagonal scroll is not a page turn")
        XCTAssertNil(ReaderSideSwipe.forward(translation: CGPoint(x: -30, y: 0)), "A nudge is not a page turn")
    }
}
#endif
