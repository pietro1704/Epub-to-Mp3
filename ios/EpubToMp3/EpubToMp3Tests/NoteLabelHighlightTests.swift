import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// The chapter text separates a footnote label from the word before it, while the rendered
/// page glues it (`word.37`). Highlight mapping must survive that, or the follow highlight
/// stays on the previous sentence. All text here is synthetic.
@MainActor
final class NoteLabelHighlightTests: XCTestCase {
    private let chapter = "First sentence here. Second sentence has a note 37 inside it. Third sentence closes."
    private let rendered = "First sentence here. Second sentence has a note37 inside it. Third sentence closes."

    func testSentenceWithGluedNoteLabelStillGetsARange() {
        let spans = [
            SentenceSpan(id: "s1", text: "First sentence here.", startChar: 0, endChar: 20),
            SentenceSpan(id: "s2", text: "Second sentence has a note 37 inside it.", startChar: 21, endChar: 61),
            SentenceSpan(id: "s3", text: "Third sentence closes.", startChar: 62, endChar: 84),
        ]
        let ranges = ReaderAudioHighlightPresentation.sentenceRanges(spans: spans, in: rendered as NSString)
        XCTAssertEqual(ranges.count, 3)
        let second = ranges["s2"].map { (rendered as NSString).substring(with: $0) }
        XCTAssertEqual(second, "Second sentence has a note37 inside it.")
        let third = ranges["s3"].map { (rendered as NSString).substring(with: $0) }
        XCTAssertEqual(third, "Third sentence closes.")
    }

    func testChunkTimelineMarksSurviveAGluedNoteLabel() throws {
        let anchor = SpeechAudioAlignment.ChunkAnchor(
            version: 1, sourceOffset: 0, sourceLength: chapter.unicodeScalars.count,
            marks: [.init(sourceOffset: 21, audioStart: 2), .init(sourceOffset: 62, audioStart: 6)])
        let timeline = try XCTUnwrap(ReaderSpokenTextResolver.chunkTimeline(
            anchor, chapterText: chapter, renderedText: rendered))
        let nsRendered = rendered as NSString
        XCTAssertEqual(timeline.points.map { $0.location },
                       [nsRendered.range(of: "Second").location, nsRendered.range(of: "Third").location])
    }

    func testMeasuredWordsAfterAGluedNoteLabelResolve() {
        let text = "Second sentence has a note 37 inside it."
        let words = [
            SpeechAudioAlignment.Word(location: 0, length: 6, start: 0, end: 1),
            SpeechAudioAlignment.Word(location: 30, length: 6, start: 1, end: 2),
        ]
        let passage = SpeechAudioAlignment.Passage(version: 1, text: text, words: words, audioStart: 0, sourceOffset: 21)
        let ranges = ReaderSpokenTextResolver.ranges(passage: passage, chapterText: chapter, renderedText: rendered)
        let after = ranges[30].map { (rendered as NSString).substring(with: $0) }
        XCTAssertEqual(after, "inside")
    }
}
