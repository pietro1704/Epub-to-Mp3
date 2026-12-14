import XCTest

/// Whole-book scroll with real finger gestures: a sideways swipe in the middle of a chapter shows the start of the
/// neighbouring chapter. Isolated fixture book, four long chapters.
@MainActor
final class WholeBookSwipeDeviceUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUpWithError() throws { continueAfterFailure = false }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private var offset: Int? {
        let label = app.staticTexts["reader.scrollOffset"].firstMatch.label
        return Int(label.replacingOccurrences(of: "offset=", with: ""))
    }

    private func drag(from start: CGVector, to end: CGVector) {
        app.coordinate(withNormalizedOffset: start)
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: end))
        pause(2)
    }

    private func scrollIntoTheChapter() throws {
        let before = try XCTUnwrap(offset)
        drag(from: CGVector(dx: 0.5, dy: 0.7), to: CGVector(dx: 0.5, dy: 0.3))
        XCTAssertGreaterThan(try XCTUnwrap(offset), before + 100, "The drag must leave the chapter start.")
    }

    /// The mini player names the chapter the reader is on.
    private func showsInPlayer(_ title: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title))
            .firstMatch.waitForExistence(timeout: 3)
    }

    private func swipe(forward: Bool, to title: String) throws {
        drag(from: CGVector(dx: forward ? 0.85 : 0.15, dy: 0.5), to: CGVector(dx: forward ? 0.15 : 0.85, dy: 0.5))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "after-swipe-to-\(title)"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(showsInPlayer(title), "The swipe must move to \(title).")
        let shown = try XCTUnwrap(offset)
        // A chapter start rests below the top bar, so its offset is zero or minus the bar's overlap.
        XCTAssertTrue((-120..<4).contains(shown), "The start of \(title) must be on screen, offset=\(shown).")
        // The bar is laid over the scrolling text, so the offset alone does not prove the first line can be read.
        let text = app.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", "offset=")).firstMatch
        let barBottom = app.navigationBars.firstMatch.frame.maxY
        XCTAssertGreaterThanOrEqual(text.frame.minY + 20, barBottom - 1,
                                    "The first line of \(title) is under the top bar.")
    }

    func testSidewaysSwipeShowsTheNeighbourChapterStart() throws {
        // Mirrors os_log into stderr, which the result bundle keeps: a phone on Wi-Fi has no syslog relay.
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "YES"
        _ = ReaderModesHarness(app: app).launch(.init(source: .fixture, layout: "scrolling", smallFont: false,
            chromeToggleEnabled: true, paginationProbeEnabled: true))
        addTeardownBlock { @MainActor in self.app.terminate() }
        try ReaderModesHarness(app: app).openBook()
        pause(3)
        XCTAssertFalse(app.descendants(matching: .any)["reader.pageIndicator"].exists,
                       "The book must open in the whole-book scroll, not in pages.")
        XCTAssertTrue(showsInPlayer("Chapter One"), "The fixture opens on its first chapter.")
        try scrollIntoTheChapter()
        try swipe(forward: true, to: "Chapter Two")
        try scrollIntoTheChapter()
        try swipe(forward: true, to: "Chapter Three")
        try scrollIntoTheChapter()
        try swipe(forward: false, to: "Chapter Two")
    }
}
