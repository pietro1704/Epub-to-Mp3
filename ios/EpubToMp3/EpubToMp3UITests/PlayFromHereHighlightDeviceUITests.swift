#if DEBUG
import CryptoKit
import Foundation
import UIKit
import XCTest

/// IOS-PLAY-FROM-HERE-HIGHLIGHT-STALE: "Play from here" on the visible page must paint the narration
/// highlight on that page without a page turn. Synthetic EPUB, isolated launch, system voice.
@MainActor
final class PlayFromHereHighlightDeviceUITests: XCTestCase {
    func testPlayFromHereOnTheVisiblePagePaintsTheHighlightWithoutAPageTurn() throws {
        continueAfterFailure = false
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PlayFromHereHighlight", withExtension: "epub"))
        let epub = try Data(contentsOf: url)
        let digest = SHA256.hash(data: epub).prefix(16).map { String(format: "%02x", $0) }.joined()
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestEPUBSeed", epub.base64EncodedString(),
            "-uiTestResetActiveReader", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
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

        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15))
        XCTAssertTrue(app.images["reader.loadingCover"].firstMatch.waitForNonExistence(timeout: 15))
        let baseline = Self.highlightPixels(in: app.screenshot())

        let play = app.descendants(matching: .any)["Play from here"].firstMatch
        // The paginated text view is taller than the screen: aim at the words of the first paragraphs on the window.
        let window = app.windows.firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        outer: for fraction in [0.213, 0.265, 0.30, 0.34] {
            let point = origin.withOffset(CGVector(dx: window.width * 0.3, dy: window.height * CGFloat(fraction)))
            let end = origin.withOffset(CGVector(dx: window.width * 0.55, dy: window.height * CGFloat(fraction)))
            point.press(forDuration: 1.5, thenDragTo: end)
            sleep(1)
            let probe = XCTAttachment(screenshot: app.screenshot())
            probe.name = "after-press-\(fraction)"
            probe.lifetime = .keepAlways
            add(probe)
            print("PFH-PROBE \(fraction) menuItems=\(app.menuItems.allElementsBoundByIndex.map(\.label)) buttons=\(app.buttons.allElementsBoundByIndex.map(\.label).filter { $0.count < 30 })")
            if play.waitForExistence(timeout: 1.5) { break outer }
        }
        if !play.exists {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "no-play-from-here"
            shot.lifetime = .keepAlways
            add(shot)
            let labels = app.descendants(matching: .any).allElementsBoundByIndex.prefix(80).map { "\($0.elementType.rawValue):\($0.label)" }
            print("PFH-DEBUG textViews=\(app.textViews.count) elements=\(labels)")
        }
        XCTAssertTrue(play.exists, "Selecting a word must offer Play from here")
        play.tap()

        let useSystemVoice = app.alerts.buttons["Listen with the system voice"].firstMatch
        XCTAssertTrue(wait(timeout: 35) {
            if useSystemVoice.exists && useSystemVoice.isHittable { useSystemVoice.tap() }
            return app.buttons["miniPlayer.playPause"].firstMatch.label == "Pause"
        }, "Playback must start")

        var best = 0
        let painted = wait(timeout: 10) {
            best = max(best, Self.highlightPixels(in: app.screenshot()) - baseline)
            return best >= 300
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "play-from-here-highlight"
        attachment.lifetime = .keepAlways
        add(attachment)
        let pause = app.buttons["miniPlayer.playPause"].firstMatch
        if pause.exists && pause.label == "Pause" { pause.tap() }
        XCTAssertTrue(painted, "The narration highlight must paint on the visible page (extra yellow pixels over the baseline of \(baseline): \(best))")
    }

    /// Pixels that are clearly yellow: the reader's own highlight colour over a light or dark page.
    private static func highlightPixels(in screenshot: XCUIScreenshot) -> Int {
        guard let image = screenshot.image.cgImage,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = image.bitsPerPixel / 8
        guard bpp >= 3 else { return 0 }
        var count = 0
        for y in stride(from: 0, to: image.height, by: 2) {
            let row = bytes + y * image.bytesPerRow
            for x in stride(from: 0, to: image.width, by: 2) {
                let p = row + x * bpp
                let (r, g, b) = image.bitmapInfo.contains(.byteOrder32Little) || image.alphaInfo == .premultipliedFirst
                    ? (Int(p[2]), Int(p[1]), Int(p[0])) : (Int(p[0]), Int(p[1]), Int(p[2]))
                if r > 150, g > 120, r - b > 40, abs(r - g) < 70 { count += 1 }
            }
        }
        return count * 4
    }

    private func wait(timeout: TimeInterval = 6, _ condition: @escaping () -> Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
#endif
