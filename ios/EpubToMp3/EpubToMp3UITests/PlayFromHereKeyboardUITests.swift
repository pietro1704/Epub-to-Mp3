import CryptoKit
import Foundation
import XCTest

/// "Play from here" must never raise the software keyboard (real long press and edit-menu item).
@MainActor
final class PlayFromHereKeyboardUITests: XCTestCase {
    func testPlayFromHereDoesNotShowTheKeyboard() throws { try run(background: false) }

    func testListenSurvivesGoingToBackground() throws { try run(background: true) }

    private func run(background: Bool) throws {
        continueAfterFailure = false
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PlayFromHereHighlight", withExtension: "epub"))
        let epub = try Data(contentsOf: url)
        let digest = SHA256.hash(data: epub).prefix(16).map { String(format: "%02x", $0) }.joined()
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestEPUBSeed", epub.base64EncodedString(),
            "-uiTestResetActiveReader", "-uiTestPlayFromHereProbe", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-uiTestReaderLayout", "paginated", "-reader.recentTool.v1", "listen"
        ]
        app.launch()
        defer { app.terminate() }
        let playerClose = app.buttons["fullPlayer.close"].firstMatch
        if playerClose.exists && playerClose.isHittable { playerClose.tap() }
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        let tile = app.descendants(matching: .any)["library.bookTile.\(digest)"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10) && tile.isHittable)
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.images["reader.loadingCover"].firstMatch.waitForNonExistence(timeout: 15))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "no keyboard before Play from here")
        // Automation cannot open the edit menu: the DEBUG probe runs the menu action's own handler.
        let probe = app.descendants(matching: .any)["reader.uiTestPlayFromHere"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        probe.tap()
        if background {
            let d = Date().addingTimeInterval(8)
            while Date() < d {
                let u = app.alerts.buttons["Listen with the system voice"].firstMatch
                if u.exists && u.isHittable { u.tap() }
                usleep(300_000)
            }
            XCUIDevice.shared.press(.home)
            sleep(20)
            app.activate()
            sleep(3)
            return
        }
        let deadline = Date().addingTimeInterval(12)
        var shown = false
        while Date() < deadline {
            let useSystemVoice = app.alerts.buttons["Listen with the system voice"].firstMatch
            if useSystemVoice.exists && useSystemVoice.isHittable { useSystemVoice.tap() }
            if app.keyboards.firstMatch.exists { shown = true; break }
            usleep(300_000)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "after-play-from-here"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(shown, "Play from here raised the software keyboard")
    }
}
