#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MAC-16E-PARITY-AUDIT: the macOS conversion result shows what the iPhone 16e JobDetail screen
/// shows (Book, State, Progress, chapters) and plays it from a Play button.
@MainActor
final class MacConversionResultDetailTests: XCTestCase {
    func testResultTextListsBookStateAndProgressLikeTheIPhoneJobDetail() {
        let snapshot = ConversionResultDetail.text(bookTitle: "Converted fixture",
                                                   chapterTitles: ["One", "Two"])
        let lines = snapshot.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        XCTAssertEqual(lines.prefix(3), [
            "\(L10n.string("jobDetail.book")): Converted fixture",
            "\(L10n.string("jobDetail.state")): \(L10n.string("convert.completed"))",
            "\(L10n.string("jobDetail.progress")): 100%",
        ])
        XCTAssertTrue(lines.contains(L10n.string("player.chapters")))
        XCTAssertTrue(lines.contains("One — \(L10n.string("convert.completed"))"))
        XCTAssertTrue(lines.contains("Two — \(L10n.string("convert.completed"))"))
    }

    func testFormOffersPlayForTheResult() {
        let form = MacConversionForm()
        XCTAssertEqual(form.playResult.title, L10n.string("player.play"))
        XCTAssertEqual(form.playResult.accessibilityIdentifier(), "convert.playResult")
    }
}
#endif
