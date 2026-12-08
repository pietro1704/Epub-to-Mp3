import CoreGraphics
import XCTest
@testable import EpubToMp3

/// FOOTNOTE-SHEET-FIT-CONTENT: the note sheet is as tall as its text plus padding,
/// capped a little above half of the screen; the jump action exists only for a note elsewhere.
final class ReaderNoteSheetSizingTests: XCTestCase {
    func testShortNoteIsContentHeightPlusPaddingAndChrome() {
        let text: CGFloat = 20
        let content = ReaderNoteSheetSizing.paddedHeight(textHeight: text)
        XCTAssertEqual(content, text + 2 * ReaderNoteSheetSizing.verticalPadding)
        let height = ReaderNoteSheetSizing.height(contentHeight: content, chromeHeight: 56, containerHeight: 800)
        XCTAssertEqual(height, 56 + content)
        XCTAssertLessThan(height, 800 * 0.25, "a one-line note opens a small sheet")
    }

    func testLongNoteIsCappedAtSixtyPercentOfTheContainer() {
        let content = ReaderNoteSheetSizing.paddedHeight(textHeight: 5_000)
        XCTAssertEqual(ReaderNoteSheetSizing.height(contentHeight: content, chromeHeight: 56, containerHeight: 800), 480)
        XCTAssertTrue(ReaderNoteSheetSizing.needsScrolling(contentHeight: content, chromeHeight: 56, containerHeight: 800))
        XCTAssertFalse(ReaderNoteSheetSizing.needsScrolling(contentHeight: 60, chromeHeight: 56, containerHeight: 800))
    }

    func testCapShrinksWithTheContainerSoLandscapeStaysUsable() {
        let content = ReaderNoteSheetSizing.paddedHeight(textHeight: 5_000)
        XCTAssertEqual(ReaderNoteSheetSizing.height(contentHeight: content, chromeHeight: 56, containerHeight: 320), 192)
    }

    func testJumpIsOnlyOfferedForANoteElsewhereInTheBook() {
        XCTAssertFalse(ReaderNoteSheetSizing.showsJump(originChapter: 3, targetChapter: 3))
        XCTAssertTrue(ReaderNoteSheetSizing.showsJump(originChapter: 3, targetChapter: 9))
    }
}
