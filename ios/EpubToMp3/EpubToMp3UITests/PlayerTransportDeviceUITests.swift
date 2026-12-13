#if DEBUG
import XCTest

/// Play/pause, next and previous (also pressed twice) from the full player and the mini player.
/// Two local tone chapters in an isolated launch: no model, network or library change.
@MainActor
final class PlayerTransportDeviceUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-uiTestPlaybackFixture", "-uiTestPlaybackLongChapters", "-uiTestIsolatedSettings",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }

    func testFullPlayerTransport() {
        let play = app.buttons["fullPlayer.playPause"].firstMatch
        if !play.waitForExistence(timeout: 10) {
            let open = app.buttons["miniPlayer.open"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 20))
            open.tap()
            XCTAssertTrue(play.waitForExistence(timeout: 10))
        }
        if play.label != "Pause" { play.tap() }
        expectChapter("Chapter 1", in: "fullPlayer.chapterAndVoice")
        app.buttons["fullPlayer.nextChapter"].firstMatch.tap()
        expectChapter("Chapter 2", in: "fullPlayer.chapterAndVoice")
        // Twice in a row: whether the first press restarts the chapter or not, chapter 1 must play.
        let previous = app.buttons["fullPlayer.previousChapter"].firstMatch
        previous.tap()
        previous.tap()
        expectChapter("Chapter 1", in: "fullPlayer.chapterAndVoice")
        expectClockAdvancing()
        play.tap()
        XCTAssertTrue(waitUntil { play.label != "Pause" }, "Pause must be accepted.")
        play.tap()
        XCTAssertTrue(waitUntil { play.label == "Pause" }, "Play must resume.")
        expectClockAdvancing()
    }

    func testMiniPlayerTransport() {
        let close = app.buttons["fullPlayer.close"].firstMatch
        if close.waitForExistence(timeout: 10) { close.tap() }
        let next = app.buttons["miniPlayer.next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        next.tap()
        expectChapter("Chapter 2", in: "miniPlayer.chapterTitle")
        let previous = app.buttons["miniPlayer.previous"].firstMatch
        previous.tap()
        previous.tap()
        expectChapter("Chapter 1", in: "miniPlayer.chapterTitle")
    }

    private func expectChapter(_ name: String, in identifier: String) {
        let label = app.staticTexts[identifier].firstMatch
        XCTAssertTrue(waitUntil { label.exists && label.label.contains(name) },
                      "Expected \(name), shown: \(label.exists ? label.label : "nothing")")
    }

    private func expectClockAdvancing() {
        let elapsed = app.staticTexts["fullPlayer.elapsed"].firstMatch
        XCTAssertTrue(elapsed.waitForExistence(timeout: 10))
        let first = elapsed.label
        XCTAssertTrue(waitUntil { elapsed.label != first }, "The clock must advance, stuck at \(first).")
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }
}
#endif
