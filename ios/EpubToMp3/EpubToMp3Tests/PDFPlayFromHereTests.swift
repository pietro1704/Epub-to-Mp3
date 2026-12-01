import PDFKit
import XCTest
@testable import EpubToMp3

/// "Play from here" on a PDF with a text layer starts at the touched passage.
final class PDFPlayFromHereTests: XCTestCase {
    func testTouchingAWordFarDownThePageStartsAtThatWord() throws {
        let lines = (1...30).map { "Line \($0) keeps the boat close to the quiet shore." } + ["Finally the zeppelin arrives."]
        let source = try PdfFixture.createMultiPage(pages: [(heading: "Harbour", body: lines.joined(separator: "\n"))])
        defer { try? FileManager.default.removeItem(at: source) }
        let document = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(document.page(at: 0))
        let text = try XCTUnwrap(page.string) as NSString
        let word = text.range(of: "zeppelin")
        let bounds = try XCTUnwrap(page.selection(for: word)).bounds(for: page)

        let character = try XCTUnwrap(PDFReadingAudioMap.character(
            at: CGPoint(x: bounds.minX + 2, y: bounds.midY), on: page))

        XCTAssertEqual(text.substring(from: character).prefix(8), "zeppelin")
    }

    /// The two extractors may disagree on one line; the rest of the page is still the narration.
    func testAPageWithOneLineThatDiffersFromTheNarrationStillStartsWhereTouched() throws {
        let before = (1...8).map { "Line \($0) keeps the boat close to the quiet shore." }
        let after = (9...16).map { "Line \($0) follows the lantern across the silent bay." }
        let shown = (before + ["Mara smiled, tall and stern."] + after).joined(separator: "\n")
        let narrated = (before + ["Mara smiled, proud and serious."] + after).joined(separator: "\n")
        let map = try PDFReadingAudioMap(metadata: metadata(narrated), pageTexts: [shown])
        let touched = (shown as NSString).range(of: "Line 12").location

        let anchor = try XCTUnwrap(map.playbackAnchor(page: 0, character: touched))

        let narration = String(String.UnicodeScalarView(narrated.unicodeScalars.dropFirst(anchor.sourceScalarOffset)))
        XCTAssertTrue(narration.hasPrefix("Line 12 follows"), String(narration.prefix(40)))
    }

    /// PDFKit may return the start and the end of a paragraph as one line, and its middle as the next.
    func testALineHoldingBothEndsOfAParagraphIsHighlightedAndStartsWhereTouched() throws {
        let before = (1...8).map { "Line \($0) keeps the boat close to the quiet shore." }
        let after = (9...16).map { "Line \($0) follows the lantern across the silent bay." }
        let middle = "The harbour bell rang twice before anyone moved."
        let shown = (before + ["Hold fast. Stay by me.", middle] + after).joined(separator: "\n")
        let narrated = (before + ["Hold fast. \(middle) Stay by me."] + after).joined(separator: "\n")
        let map = try PDFReadingAudioMap(metadata: metadata(narrated), pageTexts: [shown])

        for word in ["Hold", "fast", "harbour", "Stay", "me."] {
            let found = map.displayRange(chapter: 0, range: (narrated as NSString).range(of: word))
            let expected = (shown as NSString).range(of: word.trimmingCharacters(in: .punctuationCharacters))
            XCTAssertEqual(found?.range, expected, word)
        }
        for word in ["Hold", "harbour", "Stay"] {
            let anchor = try XCTUnwrap(map.playbackAnchor(page: 0, character: (shown as NSString).range(of: word).location))
            let narration = String(String.UnicodeScalarView(narrated.unicodeScalars.dropFirst(anchor.sourceScalarOffset)))
            XCTAssertTrue(narration.hasPrefix(word), "\(word): \(narration.prefix(30))")
        }
    }

    /// A finger lands a few points off the glyphs; the word next to it is still the one meant.
    func testTouchingJustOffAWordStillStartsAtThatLine() throws {
        let lines = (1...12).map { "Line \($0) greets Bartholomew by the quiet shore." }
        let source = try PdfFixture.createMultiPage(pages: [(heading: "Harbour", body: lines.joined(separator: "\n"))])
        defer { try? FileManager.default.removeItem(at: source) }
        let document = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(document.page(at: 0))
        let text = try XCTUnwrap(page.string) as NSString
        let line = text.range(of: "Line 12 greets Bartholomew")
        let name = text.range(of: "Bartholomew", range: line)
        let bounds = try XCTUnwrap(page.selection(for: name)).bounds(for: page)
        let last = text.range(of: "shore.", options: .backwards)
        let end = try XCTUnwrap(page.selection(for: last)).bounds(for: page)

        // Below the last line and past the end of it: no glyph is under either point.
        for point in [CGPoint(x: bounds.midX, y: bounds.minY - 5), CGPoint(x: end.maxX + 8, y: end.midY)] {
            let character = try XCTUnwrap(PDFReadingAudioMap.character(at: point, on: page), "\(point)")
            XCTAssertTrue(NSLocationInRange(character, NSRange(location: line.location, length: NSMaxRange(last) - line.location)))
        }
        // A blank corner far from any text still has no word.
        XCTAssertNil(PDFReadingAudioMap.character(at: CGPoint(x: end.maxX + 8, y: end.minY - 200), on: page))
    }

    func testAPageThatDoesNotMatchTheNarrationStaysUnavailable() throws {
        let shown = (1...12).map { "Line \($0) belongs to a completely different story." }.joined(separator: "\n")
        let narrated = (1...12).map { "Line \($0) keeps the boat close to the quiet shore." }.joined(separator: "\n")

        let map = try PDFReadingAudioMap(metadata: metadata(narrated), pageTexts: [shown])

        XCTAssertNil(map.playbackAnchor(page: 0))
    }

    private func metadata(_ narration: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["chapters": [
            ["index": "1", "name": "Harbour", "sourcePath": "page-1", "text": narration]]])
    }
}
