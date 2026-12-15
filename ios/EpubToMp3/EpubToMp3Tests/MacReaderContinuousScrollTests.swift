#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// Whole-book scroll on the Mac at the reader seam: the shared Rust model plans the window, and the
/// AppKit controller must keep the viewport still while the active chapter changes.
@MainActor
final class MacReaderContinuousScrollTests: XCTestCase {
    private func text(_ chapter: Int) -> NSAttributedString {
        NSAttributedString(
            string: (0..<120).map { "Chapter \(chapter) line \($0)." }.joined(separator: "\n"),
            attributes: [.font: NSFont.systemFont(ofSize: 17)])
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

    private struct Rig {
        let scrollView: NSScrollView
        let textView: NSTextView
        let controller: MacReaderContinuousScroll
        let activations: Box
    }

    private func makeRig(chapters: Int = 6, active: Int = 2, planner: ReaderScrollPlanner = .live) -> Rig {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 480))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        textView.isEditable = false
        textView.textStorage?.setAttributedString(text(active))
        scrollView.documentView = textView
        scrollView.layoutSubtreeIfNeeded()
        let activations = Box()
        var controller: MacReaderContinuousScroll!
        controller = MacReaderContinuousScroll(
            scrollView: scrollView, textView: textView, planner: planner,
            chapterCount: { chapters },
            render: { [unowned self] in self.text($0) },
            activated: { chapter in
                activations.chapters.append(chapter)
                // The reader re-fits the main view for the new chapter.
                let height = CGFloat(controller.height(of: chapter) ?? 1000)
                textView.setFrameSize(NSSize(width: 300, height: height))
                controller.refresh(activeHeight: height, textWidth: 300)
            })
        controller.begin(active: active)
        controller.refresh(activeHeight: 1000, textWidth: 300)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return Rig(scrollView: scrollView, textView: textView, controller: controller, activations: activations)
    }

    func testMountsNeighboursAroundTheActiveChapterAndReservesTheirScrollRange() {
        let rig = makeRig()
        XCTAssertTrue(rig.controller.isMounted(1))
        XCTAssertTrue(rig.controller.isMounted(3))
        XCTAssertLessThanOrEqual(rig.controller.mountedChapters.count, 5)
        let above = rig.controller.height(of: 1) ?? 0
        XCTAssertGreaterThan(above, 0)
        XCTAssertGreaterThanOrEqual(rig.scrollView.contentInsets.top, CGFloat(above))
        XCTAssertGreaterThan(rig.scrollView.contentInsets.bottom, 0)
    }

    func testScrollingPastTheChapterMakesTheNextOneActiveWithoutMovingTheText() {
        let rig = makeRig()
        let clip = rig.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 1050))
        rig.scrollView.reflectScrolledClipView(clip)
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 3)
        XCTAssertEqual(rig.activations.chapters, [3])
        XCTAssertEqual(clip.bounds.origin.y, 50, accuracy: 1)
    }

    func testAMountedNeighbourActivatesInPlace() {
        let rig = makeRig()
        let clip = rig.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 300))
        rig.scrollView.reflectScrolledClipView(clip)
        XCTAssertTrue(rig.controller.activateMounted(3))
        XCTAssertEqual(rig.controller.activeChapter, 3)
        // Chapter 3 now starts where chapter 2 ended: the same text is 700 points above its origin.
        XCTAssertEqual(clip.bounds.origin.y, 300 - 1000, accuracy: 1)
        XCTAssertFalse(rig.controller.activateMounted(5), "an unmounted chapter is loaded the ordinary way")
    }

    /// Review item 20: a settle with the viewport top still inside the active chapter cannot change the
    /// active chapter and must not cross into Rust.
    func testASettleThatCannotSwapMakesNoRustCalls() {
        let counter = Counter()
        let rig = makeRig(planner: countingPlanner(counter))
        let clip = rig.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 300))
        rig.scrollView.reflectScrolledClipView(clip)
        counter.calls = 0
        for _ in 1...5 { rig.controller.settle() }
        XCTAssertEqual(rig.controller.activeChapter, 2)
        XCTAssertEqual(counter.calls, 0, "\(counter.calls) Rust round trips for settles that cannot swap")

        clip.scroll(to: NSPoint(x: 0, y: 1050))
        rig.scrollView.reflectScrolledClipView(clip)
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 3, "a mounted neighbour below still takes over")
    }

    func testResizingRemeasuresTheNeighbours() {
        let rig = makeRig()
        let before = rig.controller.height(of: 3) ?? 0
        rig.textView.setFrameSize(NSSize(width: 90, height: 1000))
        rig.controller.refresh(activeHeight: 1000, textWidth: 90)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertGreaterThan(rig.controller.height(of: 3) ?? 0, before, "narrower text wraps into more lines")
        XCTAssertEqual(rig.controller.activeChapter, 2)
    }

    func testABouncePastTheFirstChapterKeepsItActive() {
        let rig = makeRig(active: 0)
        let clip = rig.scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: -40))
        rig.scrollView.reflectScrolledClipView(clip)
        rig.controller.didScroll()
        rig.controller.settle()
        XCTAssertEqual(rig.controller.activeChapter, 0)
        XCTAssertEqual(rig.activations.chapters, [])
    }

    func testDisablingReleasesNeighboursAndInsets() {
        let rig = makeRig()
        rig.controller.disable()
        XCTAssertFalse(rig.controller.isEnabled)
        XCTAssertEqual(rig.scrollView.contentInsets.top, 0)
        XCTAssertEqual(rig.scrollView.contentInsets.bottom, 0)
        XCTAssertFalse(rig.controller.isMounted(1))
    }
}
#endif
