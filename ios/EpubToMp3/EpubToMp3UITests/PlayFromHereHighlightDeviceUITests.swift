#if DEBUG
import CryptoKit
import Foundation
import UIKit
import XCTest

/// IOS-PLAY-FROM-HERE-HIGHLIGHT-STALE: "Play from here" on the visible page must paint the narration
/// highlight on that page without a page turn. Synthetic EPUB, isolated launch, system voice.
@MainActor
final class PlayFromHereHighlightDeviceUITests: XCTestCase {
    func testPlayFromHereAfterLeavingTheNarratedPagePaintsTheHighlight() throws { try run(swipes: 2) }

    /// Narration is playing on this very page and "Play from here" picks the sentence being narrated.
    func testPlayFromHereOnTheNarratedPagePaintsTheHighlight() throws { try run(swipes: 0) }

    private func run(swipes: Int) throws {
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

        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15))
        XCTAssertTrue(app.images["reader.loadingCover"].firstMatch.waitForNonExistence(timeout: 15))
        // The third paragraph holds "They followed the path": the narration must land there, not on the first one.
        let band = 0.16...0.84

        let cleanBaseline = Self.highlightPixels(in: app.screenshot(), band: band)
        // Narration is already running on the same page (first paragraph) when "Play from here" is chosen.
        let nowPlaying = app.buttons["Play"].firstMatch
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 10))
        nowPlaying.tap()
        let useSystemVoice = app.alerts.buttons["Listen with the system voice"].firstMatch
        let pauseButton = app.buttons["miniPlayer.playPause"].firstMatch
        XCTAssertTrue(wait(timeout: 35) {
            if useSystemVoice.exists && useSystemVoice.isHittable { useSystemVoice.tap() }
            return pauseButton.label == "Pause"
        }, "Playback must start")
        sleep(2)
        // The reader leaves the narrated page: swipe to another page, then ask to play from there.
        for _ in 0..<swipes { text.swipeLeft(); sleep(1) }
        sleep(1)
        let farBaseline = swipes == 0 ? cleanBaseline : Self.highlightPixels(in: app.screenshot(), band: band)

        // Automation cannot open the edit menu: the DEBUG probe runs the menu action's own handler.
        let probe = app.descendants(matching: .any)["reader.uiTestPlayFromHere"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        probe.tap()

        var best = 0
        let painted = wait(timeout: 8) {
            best = max(best, Self.highlightPixels(in: app.screenshot(), band: band) - farBaseline)
            return best >= 300
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "play-from-here-highlight"
        attachment.lifetime = .keepAlways
        add(attachment)
        if pauseButton.exists && pauseButton.label == "Pause" { pauseButton.tap() }
        XCTAssertTrue(painted, "The narration highlight must follow Play from here on the visible page (extra yellow pixels in the target paragraph over \(farBaseline): \(best))")
    }

    /// Pixels that are clearly yellow: the reader's own highlight colour over a light or dark page.
    private static func highlightPixels(in screenshot: XCUIScreenshot, band: ClosedRange<Double>) -> Int {
        guard let image = screenshot.image.cgImage,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = image.bitsPerPixel / 8
        guard bpp >= 3 else { return 0 }
        var count = 0
        for y in stride(from: Int(Double(image.height) * band.lowerBound), to: Int(Double(image.height) * band.upperBound), by: 2) {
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
