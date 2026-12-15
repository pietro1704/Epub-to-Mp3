#if DEBUG
import XCTest

/// Device proofs of three reader/player behaviours that XCUITest cannot see from outside the process.
/// The app's `-uiTestStateProbe` element (Debug builds only) exposes the idle timer, the system Now Playing
/// dictionary and the page-curl turns as one JSON accessibility value. Isolated launches: no real library,
/// settings or model are read or changed.
@MainActor
final class ReaderProofsDeviceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func probe(_ app: XCUIApplication) -> [String: Any] {
        let element = app.staticTexts["uiTest.stateProbe"].firstMatch
        guard element.waitForExistence(timeout: 10), let text = element.value as? String,
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func waitUntil(timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    private func launchReader(keepScreenOn: String) throws -> (XCUIApplication, ReaderModesHarness) {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestStateProbe", "-uiTestKeepScreenOn", keepScreenOn,
                                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let harness = ReaderModesHarness(app: app)
        harness.launch(.init(source: .fixture, layout: "paginated", smallFont: false, chromeToggleEnabled: true,
                             paginationProbeEnabled: true, flickerProbeEnabled: true, showsPageTurnOverlay: true,
                             additionalArguments: ["-uiTestPageTurnStyle", "flip"]))
        return (app, harness)
    }

    /// "Manter tela ligada" on: opening a book disables the idle timer; off: it stays enabled.
    func testKeepScreenOnHoldsTheIdleTimerOnlyWhileTheReaderIsOpenAndTheSettingIsOn() throws {
        let (onApp, onHarness) = try launchReader(keepScreenOn: "on")
        XCTAssertEqual(probe(onApp)["idleTimerDisabled"] as? Bool, false, "No reader open yet: the screen may sleep.")
        try onHarness.openBook()
        XCTAssertTrue(waitUntil { probe(onApp)["idleTimerDisabled"] as? Bool == true },
                      "Setting on and a book open must keep the screen on: \(probe(onApp))")
        onApp.terminate()

        let (offApp, offHarness) = try launchReader(keepScreenOn: "off")
        try offHarness.openBook()
        XCTAssertTrue(offApp.buttons["reader.more"].firstMatch.exists)
        XCTAssertTrue(waitUntil(timeout: 4) { probe(offApp)["idleTimerDisabled"] as? Bool == false },
                      "Setting off must leave the idle timer enabled: \(probe(offApp))")
        offApp.terminate()
    }

    /// The system Now Playing shows the narrated subchapter's own length, not the whole chapter's 70 s.
    func testNowPlayingShowsTheTocLeafDurationInsteadOfTheChapter() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestPlaybackFixture", "-uiTestPlaybackLongChapters", "-uiTestNowPlayingLeafFixture",
                               "-uiTestStateProbe", "-uiTestIsolatedSettings", "-AppleLanguages", "(en)",
                               "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(waitUntil(timeout: 30) { probe(app)["nowPlayingTitle"] as? String == "First" },
                      "Now Playing must name the subchapter: \(probe(app))")
        let state = probe(app)
        let duration = state["nowPlayingDuration"] as? Double ?? -1
        let rate = state["nowPlayingRate"] as? Double ?? 1
        XCTAssertEqual(duration * max(rate, 1), 35, accuracy: 2,
                       "The leaf lasts half of the 70 s chapter; the chapter would read 70: \(state)")
        XCTAssertLessThan(state["nowPlayingElapsed"] as? Double ?? 99, 35)
        app.terminate()
    }
}
#endif
