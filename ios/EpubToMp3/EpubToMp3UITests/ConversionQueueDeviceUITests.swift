#if DEBUG
import XCTest

/// Reordering by drag and removing waiting conversions, on three paused entries of an isolated queue.
@MainActor
final class ConversionQueueDeviceUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-uiTestFixture", "-uiTestQueueSeed", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let tab = app.tabBars.buttons["Convert"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        for _ in 0..<6 where !row("Charlie").isHittable { app.tables.firstMatch.swipeUp() }
    }

    func testDragReordersWaitingConversions() {
        XCTAssertEqual(order(), ["Alpha", "Bravo", "Charlie"])
        row("Charlie").press(forDuration: 1, thenDragTo: row("Alpha"))
        let deadline = Date().addingTimeInterval(10)
        while order().first != "Charlie" && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(order(), ["Charlie", "Alpha", "Bravo"])
    }

    func testSwipeRemovesAWaitingConversion() {
        row("Bravo").swipeLeft()
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(row("Bravo").waitForNonExistence(timeout: 5))
        XCTAssertEqual(order(), ["Alpha", "Charlie"])
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "convert.queue.entry")
            .matching(NSPredicate(format: "label == %@", "Queue \(name)")).firstMatch
    }

    /// The titles from top to bottom.
    private func order() -> [String] {
        ["Alpha", "Bravo", "Charlie"].filter { row($0).exists }
            .sorted { row($0).frame.minY < row($1).frame.minY }
    }
}
#endif
