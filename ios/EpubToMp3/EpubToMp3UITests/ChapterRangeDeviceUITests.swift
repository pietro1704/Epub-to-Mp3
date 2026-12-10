#if DEBUG
import CryptoKit
import XCTest

@MainActor
final class ChapterRangeDeviceUITests: XCTestCase {
    func testChapterRangeControlsAndConversionStart() throws {
        continueAfterFailure = false
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PlayFromHereHighlight", withExtension: "epub"))
        let epub = try Data(contentsOf: fixture)
        let id = SHA256.hash(data: epub).prefix(16).map { String(format: "%02x", $0) }.joined()
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestEPUBSeed", epub.base64EncodedString(),
            "-uiTestResetActiveReader", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        app.launch()
        defer { app.terminate() }

        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        let tile = app.descendants(matching: .any)["library.bookTile.\(id)"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.tap()
        let close = app.buttons["reader.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        close.tap()

        tile.press(forDuration: 1)
        let conversion = app.buttons["Download entire book"].firstMatch
        XCTAssertTrue(conversion.waitForExistence(timeout: 8))
        conversion.tap()

        let scope = app.buttons["convert.chapters.scope"].firstMatch
        let from = app.buttons["convert.chapters.from"].firstMatch
        let to = app.buttons["convert.chapters.to"].firstMatch
        reveal(scope, in: app)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: scope)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        XCTAssertFalse(from.exists)
        XCTAssertFalse(to.exists)

        choose("Range", from: scope, in: app)
        reveal(from, in: app)
        reveal(to, in: app)
        reveal(scope, in: app, upward: false)
        choose("All chapters", from: scope, in: app)
        XCTAssertTrue(from.waitForNonExistence(timeout: 5))
        XCTAssertFalse(to.exists)

        choose("Range", from: scope, in: app)
        reveal(from, in: app)
        choose(containing: "River Chapter", from: from, in: app)
        XCTAssertTrue((from.value as? String)?.contains("River Chapter") == true)
        choose(containing: "Lantern Chapter", from: from, in: app)
        reveal(to, in: app)
        choose(containing: "River Chapter", from: to, in: app)
        XCTAssertTrue((to.value as? String)?.contains("River Chapter") == true)
        let range = app.textFields["convert.chapters.text"].firstMatch
        reveal(range, in: app)
        XCTAssertEqual(range.value as? String, "0-1")

        let submit = app.descendants(matching: .any)["convert.submit"].firstMatch
        reveal(submit, in: app)
        submit.tap()
        let cancel = app.descendants(matching: .any)["convert.cancel"].firstMatch
        if cancel.waitForExistence(timeout: 3), cancel.isHittable, cancel.isEnabled {
            cancel.tap()
        } else {
            let entry = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier IN %@", ["convert.queue.current", "convert.queue.entry"]
            )).firstMatch
            reveal(entry, in: app)
        }
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication, upward: Bool = true) {
        for _ in 0..<6 where !element.isHittable {
            XCTAssertEqual(app.state, .runningForeground)
            if upward { app.tables.firstMatch.swipeUp() } else { app.tables.firstMatch.swipeDown() }
        }
        XCTAssertTrue(element.isHittable)
    }

    private func choose(_ label: String, from button: XCUIElement, in app: XCUIApplication) {
        button.tap()
        let option = app.buttons[label].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
    }

    private func choose(containing title: String, from button: XCUIElement, in app: XCUIApplication) {
        button.tap()
        let option = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
    }
}
#endif
