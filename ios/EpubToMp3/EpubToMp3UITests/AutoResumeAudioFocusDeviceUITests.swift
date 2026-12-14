#if DEBUG
import XCTest

@MainActor
final class AutoResumeAudioFocusDeviceUITests: XCTestCase {
    func testAutoResumedPlaybackRecoversFromAnAudioInterruption() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestAutoResumeFixture", "-uiTestInterruptAutoResume",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()
        defer { app.terminate() }

        let transport = app.buttons["miniPlayer.playPause"].firstMatch
        XCTAssertTrue(transport.waitForExistence(timeout: 20))

        func waitForTransport(_ label: String, timeout: TimeInterval, message: String) {
            let state = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", label), object: transport)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: timeout), .completed, message)
        }
        waitForTransport("Pause", timeout: 20, message: "The active scene must start the saved audiobook.")
        waitForTransport("Play", timeout: 12, message: "The simulated interruption must pause playback.")
        waitForTransport("Pause", timeout: 12, message: "Ending the interruption must restore playback.")
    }
}
#endif
