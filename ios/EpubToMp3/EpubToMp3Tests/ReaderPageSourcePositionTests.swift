import XCTest
@testable import EpubToMp3

/// Play from the top of a chapter's first page must start at the first word, not a few seconds in.
@MainActor
final class ReaderPageSourcePositionTests: XCTestCase {
    private let source = "Chapter Four The Keeper of the Keys. Boom. They knocked on the door of the hut and waited for an answer."

    func testCapitalisedHeadingStillStartsAtTheChapterStart() throws {
        let rendered = "CHAPTER FOUR\nTHE KEEPER OF THE KEYS\nBoom. They knocked on the door of the hut and waited for an answer."
        let ratio = try XCTUnwrap(ReaderPageSourcePosition.ratio(renderedAt: 0, in: rendered, source: source))
        XCTAssertEqual(Int(ratio * Double(source.unicodeScalars.count)), 0)
    }

    func testAccentsDoNotMoveTheStart() throws {
        let text = "Capítulo Quatro Os Guardiões das Chaves, disse ele em voz baixa, e todos ficaram calados na sala."
        let rendered = "CAPITULO QUATRO OS GUARDIOES DAS CHAVES, disse ele em voz baixa, e todos ficaram calados na sala."
        let ratio = try XCTUnwrap(ReaderPageSourcePosition.ratio(renderedAt: 0, in: rendered, source: text))
        XCTAssertEqual(Int(ratio * Double(text.unicodeScalars.count)), 0)
    }
}

/// A table row's cells sit side by side; a page cut between their lines would show half of a row.
@MainActor
final class ReaderTableRowPaginationTests: XCTestCase {
    private func line(_ location: Int, _ minY: CGFloat, _ maxY: CGFloat, x: CGFloat = 0)
        -> (glyphRange: NSRange, lineRect: CGRect, rect: CGRect) {
        let rect = CGRect(x: x, y: minY, width: 40, height: maxY - minY)
        return (NSRange(location: location, length: 1), rect, rect)
    }

    func testACellCentredOnATwoLineCellStaysInOneFragment() {
        // Numbers wrap to two lines ("XXXVII" / "I."); the title is one line centred on the row.
        let fragments = ReaderPaginatedTextLayout.joiningSideBySideLines([
            line(0, 52, 66), line(1, 66, 80), line(2, 59, 73, x: 50), line(3, 84, 98), line(4, 84, 98, x: 50),
        ])
        XCTAssertEqual(fragments.map(\.rect.minY), [52, 84])
        XCTAssertEqual(fragments.map(\.rect.maxY), [80, 98])
        XCTAssertEqual(fragments[0].glyphRange, NSRange(location: 0, length: 3))
    }

    func testPagesNeverStartBetweenTheLinesOfOneRow() {
        let fragments = ReaderPaginatedTextLayout.joiningSideBySideLines([
            line(0, 0, 14), line(1, 14, 28), line(2, 7, 21, x: 50), line(3, 32, 46),
        ])
        // The second row does not fit under the first: the next page starts at its top, never at 14.
        let starts = ReaderPaginatedTextLayout.pageStarts(lines: fragments.map(\.rect), usableHeight: 40)
        XCTAssertEqual(starts, [0, 32])
    }

    func testParagraphLinesThatTileThePageStaySeparate() {
        let fragments = ReaderPaginatedTextLayout.joiningSideBySideLines([line(0, 0, 14), line(1, 14, 28), line(2, 28, 42)])
        XCTAssertEqual(fragments.count, 3)
    }
}
