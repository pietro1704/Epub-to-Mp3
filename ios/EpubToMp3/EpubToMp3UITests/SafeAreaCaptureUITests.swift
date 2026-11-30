import XCTest

/// Device regression for "reader ignores the safe area when the top/bottom
/// bars are hidden". With chrome hidden the page text must still clear the
/// status bar / notch at the top and the home indicator at the bottom.
///
/// A test-only probe exposes the first visible glyph's actual window position
/// and page range. This catches a sibling navigation bar overlapping text,
/// which the outer UITextView frame cannot reveal on its own.
@MainActor
final class SafeAreaCaptureUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws { continueAfterFailure = false }

    func testReaderRespectsSafeAreaWithChromeHidden() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        // Isolated settings keep -uiTestResetReaderPosition away from the real reading progress on a device.
        app.launchArguments += ["-uiTestFixture", "-uiTestIsolatedSettings"]
        // Pin paginated mode: this test inspects a single page's text frame.
        // In scroll mode the whole book is rendered, so enumerating every text
        // element takes minutes and the run times out.
        app.launchArguments += [
            "-uiTestResetReaderPosition", "-uiTestReaderLayout", "paginated",
            "-uiTestPaginationProbe",
            // The default test overlay covers both halves of the page and would take the centre tap as a page turn.
            "-uiTestNoPageTurnOverlay",
        ]
        app.launch()

        let firstBook = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "library.bookTile.")
        ).firstMatch
        guard firstBook.waitForExistence(timeout: 20) else {
            throw XCTSkip("No book in library.")
        }
        guardForeground(app)
        firstBook.tap()
        guard app.buttons["reader.more"].firstMatch.waitForExistence(timeout: 20) else {
            throw XCTSkip("Reader did not open.")
        }
        sleep(2)
        attach(app, "01-chrome-shown")

        let window = app.windows.firstMatch
        let probe = app.staticTexts["reader.paginationProbe"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10), "reader must expose glyph geometry for this test")

        func values() -> [String: Int] {
            Dictionary(uniqueKeysWithValues: probe.label.split(separator: ";").compactMap { item in
                let pair = item.split(separator: "=", maxSplits: 1)
                guard pair.count == 2, let value = Int(pair[1]) else { return nil }
                return (String(pair[0]), value)
            })
        }

        let shown = values()
        XCTAssertGreaterThan(shown["total"] ?? 0, 1, "long fixture must produce multiple reachable pages")
        XCTAssertGreaterThanOrEqual(shown["firstY"] ?? 0, Int(window.frame.minY),
            "chrome shown: first glyph must be in the window")
        let close = app.buttons["reader.close"].firstMatch
        XCTAssertTrue(close.exists, "chrome shown: host navigation bar must be visible")
        XCTAssertGreaterThanOrEqual(shown["firstY"] ?? 0, Int(close.frame.maxY.rounded()),
            "chrome shown: no glyph may render behind the host navigation bar")

        // Hide chrome.
        // Kept for the failure message: before and after tell a dropped tap from a page turn.
        let beforeTap = probe.label
        guardForeground(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        attach(app, "02-chrome-hidden")
        XCTAssertFalse(close.exists, "chrome hidden: the host navigation bar must be removed; probe: "
            + app.staticTexts["reader.paginationProbe"].firstMatch.label + "; before the tap: " + beforeTap)

        // Turn a page to persist reading progress. This triggers the host's
        // UserDefaults-driven render path that previously resurrected the
        // navigation bar above the immersive reader.
        let nextPage = app.buttons["reader.pageTurn.right"].firstMatch
        XCTAssertTrue(nextPage.waitForExistence(timeout: 5))
        guardForeground(app)
        nextPage.tap()
        sleep(1)

        let hidden = values()
        XCTAssertFalse(close.exists, "a host re-render must not restore navigation over immersive text")
        XCTAssertEqual(hidden["viewportTop"], hidden["safeTop"],
            "chrome hidden: the text viewport must begin at the real safe area")
        XCTAssertEqual(hidden["viewportBottom"], hidden["safeBottom"],
            "chrome hidden: the text viewport must end at the home-indicator safe area")
        XCTAssertGreaterThan(hidden["first"] ?? 0, shown["first"] ?? -1,
            "next page must advance the visible character range")
        XCTAssertGreaterThan(hidden["total"] ?? 0, 1, "page count must remain valid after re-render")
        XCTAssertNotEqual(hidden["viewportHeight"], shown["viewportHeight"],
            "chrome transition must recalculate the paginated viewport")
    }

    /// Best effort: XCUITest cannot promise to expose every system overlay.
    private func guardForeground(_ app: XCUIApplication) {
        XCTAssertEqual(app.state, .runningForeground, "The app is not in the foreground; stopping")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "A system alert is present; stopping")
        let foreign = NSPredicate(format: "identifier CONTAINS[c] 'notification' OR identifier CONTAINS[c] 'banner' "
            + "OR identifier CONTAINS[c] 'pictureinpicture' OR label CONTAINS[c] 'picture in picture'")
        XCTAssertFalse(springboard.descendants(matching: .any).matching(foreign).firstMatch.exists,
                       "A notification or floating window is present; stopping")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        // App-only capture: the device screen may hold other content.
        guardForeground(app)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
