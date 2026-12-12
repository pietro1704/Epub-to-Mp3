#if DEBUG
import XCTest

/// The reader must lay the text out at the saved size as soon as the app reopens, without touching the slider.
@MainActor
final class ReaderFontSizeRelaunchDeviceUITests: XCTestCase {
    private func launch(keepState: Bool) -> (XCUIApplication, ReaderModesHarness) {
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestFixture", "-uiTestPlaybackFixture", "-uiTestResetReaderPosition", "-uiTestChromeToggle",
            "-uiTestPaginationProbe", "-uiTestNoPageTurnOverlay", "-uiTestReaderLayout", "paginated",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ] + (keepState ? ["-uiTestKeepIsolatedState"] : [])
        app.launch()
        return (app, ReaderModesHarness(app: app))
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openReader(_ app: XCUIApplication, _ harness: ReaderModesHarness) {
        let viewport = app.scrollViews["reader.viewport"].firstMatch
        if !viewport.waitForExistence(timeout: 8) {
            XCTAssertNoThrow(try harness.openBook(titleContaining: "UI Test Book", timeout: 30))
        }
        XCTAssertTrue(viewport.waitForExistence(timeout: 30))
    }

    private func pageCount(_ harness: ReaderModesHarness) -> Int {
        var last = 0
        var stableSince = Date()
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            let total = harness.paginationMetrics?.total ?? 0
            if total != last { last = total; stableSince = Date() }
            if total > 0, Date().timeIntervalSince(stableSince) > 2 { return total }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return last
    }

    func testSavedFontSizeIsAppliedOnReopen() {
        continueAfterFailure = false
        let (first, harness) = launch(keepState: false)
        openReader(first, harness)
        let standard = pageCount(harness)
        harness.toggleChromeAndSettle(visible: true, timeout: 10)
        harness.activateReaderTool(identifier: "reader.settings.toggle", title: "Reader settings")
        let slider = first.sliders["reader.settings.fontSize"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        // A horizontal drag near the bottom edge is the system's app switcher: bring the slider well above it first.
        let limit = first.windows.firstMatch.frame.height * 0.7
        for _ in 0..<3 where slider.frame.midY > limit { first.tables.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(slider.frame.midY, limit, "Never drag in the home-indicator area.")
        XCTAssertTrue(slider.isHittable)
        let before = String(describing: slider.value)
        // The preset slider snaps, which defeats `adjust`; drag its thumb from the 24 pt notch to the right.
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        let after = String(describing: slider.value)
        attach("settings-after-slider")
        first.navigationBars.buttons["Done"].firstMatch.tap()
        let chosen = pageCount(harness)
        XCTAssertGreaterThan(chosen, standard, "A larger size must need more pages. Slider \(before) -> \(after); \(harness.paginationMetrics?.values ?? [:])")
        attach("reader-larger")
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        first.terminate()

        let (second, reopened) = launch(keepState: true)
        defer { second.terminate() }
        openReader(second, reopened)
        attach("reader-reopened")
        XCTAssertEqual(pageCount(reopened), chosen, "The saved size must apply on reopen, before any slider touch.")
    }
}
#endif
