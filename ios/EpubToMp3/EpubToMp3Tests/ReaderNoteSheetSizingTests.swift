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

    func testJumpIsDroppedOnlyForANoteInTheSameChapter() {
        XCTAssertFalse(ReaderNoteSheetSizing.showsJump(originChapter: 3, targetChapter: 3, targetIsNote: true))
        XCTAssertTrue(ReaderNoteSheetSizing.showsJump(originChapter: 3, targetChapter: 3, targetIsNote: false))
        XCTAssertTrue(ReaderNoteSheetSizing.showsJump(originChapter: 3, targetChapter: 9, targetIsNote: true))
    }

    /// NOTE-SHEET-CROSSREF-KEEPS-JUMP: the client only reads the parser's list of note links.
    @MainActor func testNoteLinkIsReadFromTheChapterList() throws {
        func chapter(_ links: [String]?) -> EbookFulltext.Chapter {
            .init(index: 1, name: "A", text: "x", html: nil, css: nil, charCount: nil, segments: nil, noteLinks: links)
        }
        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "b.xhtml#caf%C3%A9"))
        XCTAssertTrue(ReaderNoteTarget.isNote(url: url, in: chapter(["b.xhtml#café"])))
        XCTAssertFalse(ReaderNoteTarget.isNote(url: url, in: chapter(["b.xhtml#other"])))
        XCTAssertFalse(ReaderNoteTarget.isNote(url: url, in: chapter(nil)))
    }
}
