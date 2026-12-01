import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import EpubToMp3

final class ReaderSavedHighlightsTests: XCTestCase {
    func testRemovingTheLastSavedHighlightRestoresOriginalBookBackground() {
        let source = NSAttributedString(string: "First selected text. Next passage.", attributes: [.backgroundColor: HighlightColor.blue.platformColor])
        let bookmark = mark(start: 6, end: 19, text: "selected text")
        let painted = ReaderSavedHighlights.repaint(source, highlights: [bookmark])
        XCTAssertNotNil(ReaderSavedHighlights.target(at: NSRange(location: 8, length: 3), highlights: [bookmark], in: painted))
        let removed = ReaderSavedHighlights.repaint(painted, highlights: [])
        XCTAssertEqual(removed, source)
        XCTAssertEqual(removed.string, source.string)
    }

    func testRemovalDoesNotChangeAnotherHighlightOrTextAndRangesStayBounded() {
        let source = NSAttributedString(string: "First selected text. Next passage.")
        let first = mark(start: 6, end: 19, text: "selected text")
        let second = mark(start: 21, end: 33, text: "Next passage")
        let painted = ReaderSavedHighlights.repaint(source, highlights: [first, second])
        let removed = ReaderSavedHighlights.repaint(painted, highlights: [second])
        XCTAssertNil(removed.attribute(.backgroundColor, at: 8, effectiveRange: nil))
        XCTAssertNotNil(removed.attribute(.backgroundColor, at: 23, effectiveRange: nil))
        XCTAssertEqual(ReaderSavedHighlights.target(at: NSRange(location: 23, length: 2),
            highlights: [second], in: removed)?.id, second.id)
        XCTAssertNil(ReaderSavedHighlights.target(at: NSRange(location: NSNotFound, length: 1), highlights: [second], in: removed))
        XCTAssertNil(ReaderSavedHighlights.target(at: NSRange(location: 23, length: Int.max), highlights: [second], in: removed))
    }

    func testNativeWordSelectionCanTargetAPartialHighlightInsideTheWord() {
        let source = NSAttributedString(string: "prefix highlighted suffix")
        let bookmark = mark(start: 9, end: 14, text: "ghlig")
        let word = (source.string as NSString).range(of: "highlighted")
        XCTAssertEqual(ReaderSavedHighlights.target(at: word, highlights: [bookmark], in: source)?.id, bookmark.id)
    }

    func testPlaybackOffsetUsesUnicodeScalarBoundariesInsteadOfUTF16Length() throws {
        let source = "😀 Text continues"
        XCTAssertEqual(try XCTUnwrap(ReaderSavedHighlights.playbackRatio(selection: NSRange(location: 3, length: 4),
            rendered: source, source: source)), 2.0 / Double(source.unicodeScalars.count), accuracy: 0.0000001)
        XCTAssertNil(ReaderSavedHighlights.playbackRatio(selection: NSRange(location: -1, length: 1),
            rendered: source, source: source))
        let shortSource = String(repeating: "a", count: 15) + "HELLO!!"
        let ratio = try XCTUnwrap(ReaderSavedHighlights.playbackRatio(selection: NSRange(location: 15, length: 5),
            rendered: shortSource, source: shortSource))
        XCTAssertEqual(Int((ratio * Double(shortSource.unicodeScalars.count)).rounded(.down)), 15)
    }

    func testPlaybackStartsAtTheSelectedSourceOccurrenceAfterWhitespaceNormalization() throws {
        let rendered = "😀 First repeated text. Second repeated text."
        let source = "😀 First   repeated text.\n\nSecond  repeated text."
        let selection = (rendered as NSString).range(of: "repeated text.", options: .backwards)
        let expected = Double("😀 First   repeated text.\n\nSecond  ".unicodeScalars.count) / Double(source.unicodeScalars.count)
        XCTAssertEqual(try XCTUnwrap(ReaderSavedHighlights.playbackRatio(selection: selection,
            rendered: rendered, source: source)), expected, accuracy: 0.0000001)
        // An ambiguous selection still plays, from the occurrence closest to the same relative position.
        XCTAssertEqual(try XCTUnwrap(ReaderSavedHighlights.playbackRatio(selection: NSRange(location: 0, length: 6),
            rendered: "repeat", source: "repeat repeat")), 0, accuracy: 0.0000001)
    }

    /// IOS-PLAY-FROM-HERE-IGNORED: the displayed chapter and the extracted source differ in real books
    /// (character references, list bullets, table cells). Play from here must still find the selected word.
    @MainActor
    func testPlayFromHereFindsTheWordWhenTheDisplayedTextDiffersFromTheExtractedSource() throws {
        let blocks = [
            "numeric character reference": "<p>The gardener&#8217;s lantern glowed. A lantern waited.</p>",
            "named character reference": "<p>Caf&eacute; lantern glowed. A lantern waited.</p>",
            "list": "<ul><li>First lantern glowed.</li><li>A lantern waited.</li></ul>",
            "table": "<table><tr><td>First lantern</td><td>A lantern waited.</td></tr></table>",
        ]
        let suite = "play-from-here-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ReaderTextSettings(settings: AppSettings(defaults: defaults))
        for (label, block) in blocks {
            let html = "<html><body><p>An opening line.</p>\(block)<p>A closing line.</p></body></html>"
            let source = EpubFallbackText.stripHTML(html).trimmingCharacters(in: .whitespacesAndNewlines)
            let output = try XCTUnwrap(EpubHtmlRenderer.render(html: html, css: nil, textSettings: settings))
            let rendered = NSAttributedString(output).string
            // The second "lantern": the word alone is ambiguous.
            let selection = (rendered as NSString).range(of: "lantern", options: .backwards)
            let ratio = ReaderSavedHighlights.playbackRatio(selection: selection, rendered: rendered, source: source)
            XCTAssertNotNil(ratio, "\(label): Play from here must never be ignored")
            guard let ratio else { continue }
            let offset = Int((ratio * Double(source.unicodeScalars.count)).rounded(.down))
            let tail = String(String.UnicodeScalarView(source.unicodeScalars.dropFirst(offset)))
            XCTAssertTrue(tail.hasPrefix("lantern waited"), "\(label): started at \(tail.prefix(30))")
        }
    }

    private func mark(start: Int, end: Int, text: String) -> Bookmark {
        Bookmark(id: UUID(), bookId: "book", chapterIndex: 0, chapterTitle: "Chapter",
            startChar: start, endChar: end, selectedText: text, note: nil, color: .yellow, createdAt: .distantPast)
    }

    func testPlayFromHereAnchorIsTheDisplayedTextAtTheSelection() {
        let rendered = "Intro \u{1F600} line. The second lantern waited by the door while nobody was looking at it."
        let start = (rendered as NSString).range(of: "lantern")
        XCTAssertEqual(ReaderSavedHighlights.playbackAnchor(selection: start, rendered: rendered),
                       "lantern waited by the door while nobody was look")
        XCTAssertNil(ReaderSavedHighlights.playbackAnchor(
            selection: NSRange(location: (rendered as NSString).length + 1, length: 1), rendered: rendered))
    }
}
