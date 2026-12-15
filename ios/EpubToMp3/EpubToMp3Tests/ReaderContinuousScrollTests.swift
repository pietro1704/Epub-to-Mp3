import XCTest
@testable import EpubToMp3

#if os(iOS)
import UIKit

/// Whole-book scroll at the reader seam: the shared Rust model plans the window, and the
/// UIKit controller must keep the viewport still while the active chapter changes.
@MainActor
final class ReaderContinuousScrollTests: XCTestCase {
    private func text(_ chapter: Int) -> NSAttributedString {
        NSAttributedString(
            string: (0..<120).map { "Chapter \(chapter) line \($0)." }.joined(separator: "\n"),
            attributes: [.font: UIFont.systemFont(ofSize: 17)])
    }

    private struct Rig {
        let scrollView: UIScrollView
        let textView: UITextView
        let controller: ReaderContinuousScroll
        let activations: Box
    }

    private final class Box { var chapters: [Int] = [] }
    private final class Counter { var calls = 0 }

    /// The live Rust planner, counting every JSON round trip.
    private func countingPlanner(_ counter: Counter) -> ReaderScrollPlanner {
        ReaderScrollPlanner { request in
            counter.calls += 1
            return try ReaderScrollPlanner.live.transport(request)
        }
    }

    private func makeRig(chapters: Int = 6, active: Int = 2, planner: ReaderScrollPlanner = .live) -> Rig {
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let textView = UITextView(frame: CGRect(x: 10, y: 0, width: 300, height: 1000))
        textView.isScrollEnabled = false
        textView.attributedText = text(active)
        scrollView.addSubview(textView)
        let activations = Box()
        var controller: ReaderContinuousScroll!
        controller = ReaderContinuousScroll(
            scrollView: scrollView, textView: textView, planner: planner,
            chapterCount: { chapters },
            render: { [unowned self] in self.text($0) },
            activated: { chapter in
                activations.chapters.append(chapter)
                // The reader re-measures the main view for the new chapter.
                controller.refresh(activeHeight: CGFloat(controller.height(of: chapter) ?? 1000), textWidth: 300)
            })
        controller.begin(active: active)
        controller.refresh(activeHeight: 1000, textWidth: 300)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return Rig(scrollView: scrollView, textView: textView, controller: controller, activations: activations)
    }

    func testFollowHoldsForANeighbourLineAlreadyOnScreenAndMovesForOneFarAway() {
        let rig = makeRig()
        rig.scrollView.contentOffset = CGPoint(x: 0, y: 700)
        // The start of the next chapter sits just below the active chapter: inside the 480 pt viewport.
        XCTAssertEqual(rig.controller.neighbourSpokenLineIsVisible(chapter: 3, characterOffset: { _ in 0 }), true)
        // A line deep in that chapter is far below the viewport: the reader must move.
        XCTAssertEqual(rig.controller.neighbourSpokenLineIsVisible(chapter: 3, characterOffset: { $0.count - 10 }), false)
        // A line already scrolled past above the viewport also needs a move.
        rig.scrollView.contentOffset = CGPoint(x: 0, y: 300)
        XCTAssertEqual(rig.controller.neighbourSpokenLineIsVisible(chapter: 1, characterOffset: { _ in 0 }), false)
    }

    func testFollowLeavesTheActiveAndUnmountedChaptersToTheExistingCheck() {
        let rig = makeRig()
        XCTAssertNil(rig.controller.neighbourSpokenLineIsVisible(chapter: 2, characterOffset: { _ in 0 }))
        XCTAssertNil(rig.controller.neighbourSpokenLineIsVisible(chapter: 5, characterOffset: { _ in 0 }))
    }

    func testFollowHoldsWhileTheUserIsScrolling() {
        let rig = makeRig()
        XCTAssertEqual(rig.controller.neighbourSpokenLineIsVisible(
            chapter: 3, characterOffset: { $0.count - 10 }, userScrolledRecently: true), true)
    }

    func testMountsNeighboursAroundTheActiveChapterAndReservesTheirScrollRange() {
        let rig = makeRig()
        XCTAssertTrue(rig.controller.mountedChapters.contains(2))
        XCTAssertTrue(rig.controller.isMounted(1))
        XCTAssertTrue(rig.controller.isMounted(3))
        XCTAssertLessThanOrEqual(rig.controller.mountedChapters.count, 5)
        let above = rig.controller.height(of: 1) ?? 0
        XCTAssertGreaterThan(above, 0)
        XCTAssertGreaterThanOrEqual(rig.scrollView.contentInset.top, CGFloat(above))
        XCTAssertGreaterThan(rig.scrollView.contentInset.bottom, 0)
    }

    func testScrollingPastTheActiveChapterHandsTheMainViewToTheNextOneWithoutMovingText() throws {
        let rig = makeRig()
        let activeHeight = try XCTUnwrap(rig.controller.height(of: 2))
        rig.scrollView.contentOffset.y = CGFloat(activeHeight) + 50
        rig.controller.didScroll()
        XCTAssertEqual(rig.controller.activeChapter, 3)
        XCTAssertEqual(rig.activations.chapters, [3])
        XCTAssertTrue(rig.textView.attributedText.string.hasPrefix("Chapter 3 line 0."))
        XCTAssertEqual(rig.scrollView.contentOffset.y, 50, accuracy: 0.5)
        XCTAssertTrue(rig.controller.isMounted(2), "the chapter just left stays mounted above")
    }

    func testScrollingBackIntoThePreviousChapterUsesNegativeOffsets() throws {
        let rig = makeRig()
        rig.scrollView.contentOffset.y = -40
        rig.controller.didScroll()
        XCTAssertEqual(rig.controller.activeChapter, 1)
        let previousHeight = try XCTUnwrap(rig.controller.height(of: 1))
        XCTAssertEqual(rig.scrollView.contentOffset.y, CGFloat(previousHeight) - 40, accuracy: 0.5)
    }

    func testActivatingAMountedNeighbourKeepsTheViewportWhereItWas() throws {
        let rig = makeRig()
        rig.scrollView.contentOffset.y = 120
        let activeHeight = try XCTUnwrap(rig.controller.height(of: 2))
        XCTAssertTrue(rig.controller.activateMounted(3))
        XCTAssertEqual(rig.controller.activeChapter, 3)
        XCTAssertEqual(rig.scrollView.contentOffset.y, 120 - CGFloat(activeHeight), accuracy: 0.5)
        XCTAssertFalse(rig.controller.activateMounted(5), "an unmounted chapter is a normal chapter change")
    }

    func testSettlingAtScrollEndActivatesTheChapterUnderTheViewportTop() {
        let rig = makeRig()
        rig.scrollView.contentOffset.y = 1200
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 3)
    }

    /// Review item 20: an overscroll at the book top, or a settle with the viewport top still inside the
    /// active chapter, cannot change the active chapter and must not cross into Rust on every tick.
    func testScrollTicksThatCannotSwapMakeNoRustCalls() throws {
        let counter = Counter()
        let rig = makeRig(active: 0, planner: countingPlanner(counter))
        XCTAssertTrue(rig.controller.isMounted(1))
        counter.calls = 0
        for tick in 1...10 {
            rig.scrollView.contentOffset.y = CGFloat(-10 * tick)
            rig.controller.didScroll()
        }
        rig.scrollView.contentOffset.y = 300
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 0)
        XCTAssertEqual(counter.calls, 0, "\(counter.calls) Rust round trips for scroll ticks that cannot swap")

        let activeHeight = try XCTUnwrap(rig.controller.height(of: 0))
        rig.scrollView.contentOffset.y = CGFloat(activeHeight) + 50
        rig.controller.didScroll()
        XCTAssertEqual(rig.controller.activeChapter, 1, "a mounted neighbour below still takes over")
    }

    func testResizingRemeasuresTheNeighbours() {
        let rig = makeRig()
        let before = rig.controller.height(of: 3) ?? 0
        rig.textView.frame.size.width = 90
        rig.controller.refresh(activeHeight: 1000, textWidth: 90)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertGreaterThan(rig.controller.height(of: 3) ?? 0, before, "narrower text wraps into more lines")
        XCTAssertEqual(rig.controller.activeChapter, 2)
    }

    func testABouncePastTheFirstChapterKeepsItActive() {
        let rig = makeRig(active: 0)
        rig.scrollView.contentOffset = CGPoint(x: 0, y: -40)
        rig.controller.didScroll()
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 0)
        XCTAssertEqual(rig.activations.chapters, [])
    }

    func testDisablingRestoresPlainChapterScrolling() {
        let rig = makeRig()
        rig.controller.disable()
        XCTAssertFalse(rig.controller.isEnabled)
        XCTAssertEqual(rig.scrollView.contentInset.top, 0)
        XCTAssertEqual(rig.scrollView.contentInset.bottom, 0)
        XCTAssertTrue(rig.controller.mountedChapters.isEmpty)
    }
}

final class ReaderScrollPlannerTests: XCTestCase {
    func testRustModelResolvesAcrossChapterBoundaries() throws {
        let planner = ReaderScrollPlanner.live
        let window = ReaderScrollPlanner.Window(first: 0, last: 2)
        let heights: [Double?] = [100, 100, 100]
        let position = try planner.resolve(window: window, heights: heights, estimate: 100, windowOffset: 150)
        XCTAssertEqual(position, .init(chapter: 1, offset: 50))
        let back = try planner.windowOffset(window: window, heights: heights, estimate: 100,
                                            position: .init(chapter: 2, offset: 10))
        XCTAssertEqual(back, 210)
    }

    func testRustModelBoundsTheMountedWindow() throws {
        let heights: [Double?] = Array(repeating: 300, count: 40)
        let window = try XCTUnwrap(ReaderScrollPlanner.live.planWindow(
            chapterCount: 40, position: .init(chapter: 20, offset: 10), heights: heights, estimate: 300, viewport: 800))
        XCTAssertTrue(window.contains(20))
        XCTAssertLessThanOrEqual(window.chapters.count, 5)
    }

    func testLayoutRawValueKeepsPersistedScrollingMeaningTheWholeBook() {
        XCTAssertTrue(ReaderLayout.scrolling.scrollsAcrossChapters)
        XCTAssertFalse(ReaderLayout.chapterScrolling.scrollsAcrossChapters)
        XCTAssertFalse(ReaderLayout.paginated.scrollsAcrossChapters)
    }
}
#endif
