import XCTest

#if DEBUG
/// EPUB-TOC-FROM-HEADINGS on a device: one spine item, three chapter headings and a nav with a
/// single entry, in an isolated launch.
@MainActor
final class HeadingContentsDeviceUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    func testContentsListTheChaptersByTheirHeadings() {
        continueAfterFailure = false
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestEPUBSeed", Self.fixture,
            "-uiTestResetActiveReader", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()

        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        guardForeground()
        library.tap()
        let tile = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "library.bookTile.", "Synthetic Headings"
        )).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "The synthetic EPUB must be in the isolated library")
        guardForeground()
        tile.tap()

        XCTAssertTrue(app.buttons["reader.more"].firstMatch.waitForExistence(timeout: 20))
        guardForeground()
        ReaderModesHarness(app: app).activateReaderTool(identifier: "reader.toc.toggle", title: "Contents")
        let table = app.tables["reader.toc"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 8))
        for number in 1...3 {
            let title = "Capítulo \(number)"
            let row = table.cells.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Contents must list \(title)")
        }
    }

    private func guardForeground() {
        XCTAssertEqual(app.state, .runningForeground, "The app is not in the foreground; stopping")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "A system alert is present; stopping")
        let foreign = NSPredicate(format: "identifier CONTAINS[c] 'notification' OR identifier CONTAINS[c] 'banner' "
            + "OR identifier CONTAINS[c] 'pictureinpicture' OR label CONTAINS[c] 'picture in picture'")
        XCTAssertFalse(springboard.descendants(matching: .any).matching(foreign).firstMatch.exists,
                       "A notification or floating window is present; stopping")
    }

    /// Synthetic book, base64 because launch arguments carry the seed.
    private static let fixture = ""
        + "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"
}
#endif
