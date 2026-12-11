#if DEBUG
import XCTest

/// A speed chosen in the player must survive killing and reopening the app.
@MainActor
final class PlaybackSpeedPersistDeviceUITests: XCTestCase {
    private func launch(keepState: Bool, book: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestFixture", "-uiTestPlaybackFixture", "-uiTestResetReaderPosition",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ] + (keepState ? ["-uiTestKeepIsolatedState"] : [])
            + (book.map { ["-uiTestSecondBook", "-uiTestPlaybackBookID", $0] } ?? [])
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

    /// Each book keeps its own speed; a book without one plays at the general speed.
    func testEachBookKeepsItsOwnSpeed() {
        continueAfterFailure = false
        func choose(_ label: String, in app: XCUIApplication) {
            let rate = app.buttons["miniPlayer.rate"].firstMatch
            XCTAssertTrue(rate.waitForExistence(timeout: 20))
            rate.tap()
            let option = app.buttons[label].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            XCTAssertTrue(rate.staticTexts[label].waitForExistence(timeout: 5))
        }
        func expect(_ label: String, in app: XCUIApplication, _ message: String) {
            let rate = app.buttons["miniPlayer.rate"].firstMatch
            XCTAssertTrue(rate.waitForExistence(timeout: 20))
            XCTAssertTrue(rate.staticTexts[label].waitForExistence(timeout: 5),
                          "\(message) Shown instead: \(rate.label) \(rate.staticTexts.allElementsBoundByIndex.map(\.label))")
        }
        let one = launch(keepState: false, book: "ui-test-book")
        choose("1.5x", in: one)
        one.terminate()
        let two = launch(keepState: true, book: "ui-test-book-2")
        expect("1x", in: two, "A book without its own speed plays at the general speed, not the other book's.")
        choose("2x", in: two)
        two.terminate()
        let backToOne = launch(keepState: true, book: "ui-test-book")
        expect("1.5x", in: backToOne, "The first book keeps 1.5x.")
        backToOne.terminate()
        let backToTwo = launch(keepState: true, book: "ui-test-book-2")
        defer { backToTwo.terminate() }
        expect("2x", in: backToTwo, "The second book keeps 2x.")
    }
}
#endif
