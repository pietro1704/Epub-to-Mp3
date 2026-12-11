#if DEBUG
import XCTest

/// A speed chosen in the player must survive killing and reopening the app.
@MainActor
final class PlaybackSpeedPersistDeviceUITests: XCTestCase {
    private func launch(keepState: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestFixture", "-uiTestPlaybackFixture", "-uiTestResetReaderPosition",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ] + (keepState ? ["-uiTestKeepIsolatedState"] : [])
        app.launch()
        return app
    }

    func testChosenSpeedSurvivesRelaunch() {
        continueAfterFailure = false
        let first = launch(keepState: false)
        let rate = first.buttons["miniPlayer.rate"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 20))
        rate.tap()
        let option = first.buttons["1.5x"].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        XCTAssertTrue(rate.staticTexts["1.5x"].waitForExistence(timeout: 5))
        first.terminate()

        let second = launch(keepState: true)
        defer { second.terminate() }
        let reopened = second.buttons["miniPlayer.rate"].firstMatch
        XCTAssertTrue(reopened.waitForExistence(timeout: 20))
        XCTAssertTrue(reopened.staticTexts["1.5x"].waitForExistence(timeout: 5),
                      "The speed chosen before the app was killed must be kept.")
    }
}
#endif
