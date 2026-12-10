import XCTest
@testable import EpubToMp3

/// PERF-APPLE-NARRATION-HOT-PATH: the follower and the highlight ask for the same passage many times a second.
/// Whole-chapter work (regex match, sentence split, repaint) must run once per chapter text and passage, while
/// the results stay what they were. All text here is synthetic.
@MainActor
final class NarrationHotPathTests: XCTestCase {
    private let chapter = "First sentence here. Second sentence has a note 37 inside it. Third sentence closes."
    private let rendered = "First sentence here. Second sentence has a note37 inside it. Third sentence closes."

    private var passage: SpeechAudioAlignment.Passage {
        SpeechAudioAlignment.Passage(
            version: 1, text: "Second sentence has a note 37 inside it.",
            words: [.init(location: 0, length: 6, start: 0, end: 1), .init(location: 30, length: 6, start: 1, end: 2)],
            audioStart: 0, sourceOffset: 21)
    }

    func testRepeatedPassageLookupsMatchTheChapterOnce() {
        ReaderSpokenTextResolver.resetMemoForTesting()
        for _ in 0..<50 {
            let ranges = ReaderSpokenTextResolver.ranges(passage: passage, chapterText: chapter, renderedText: rendered)
            XCTAssertEqual(ranges[30].map { (rendered as NSString).substring(with: $0) }, "inside")
        }
        XCTAssertEqual(ReaderSpokenTextResolver.matchComputationCount, 1,
                       "50 position ticks inside one passage must resolve it once")
    }

    func testChangedRenderedTextIsResolvedAgain() {
        ReaderSpokenTextResolver.resetMemoForTesting()
        _ = ReaderSpokenTextResolver.ranges(passage: passage, chapterText: chapter, renderedText: rendered)
        let reflowed = "Intro line.\n" + rendered
        let ranges = ReaderSpokenTextResolver.ranges(passage: passage, chapterText: chapter, renderedText: reflowed)
        XCTAssertEqual(ReaderSpokenTextResolver.matchComputationCount, 2)
        XCTAssertEqual(ranges[30].map { (reflowed as NSString).substring(with: $0) }, "inside")
    }

    func testSystemVoiceWordsSplitTheChapterOnce() {
        let chapter = EbookFulltext.Chapter(index: 1, name: "Chapter", text: rendered, html: nil, css: nil,
                                            charCount: nil, segments: nil)
        let mapper = SpokenWordMapper()
        var splits = 0
        mapper.splitSentences = { splits += 1; return $0.splitSentences() }
        let utterance = "Second sentence has a note37 inside it."
        let words = utterance.split(separator: " ").map { (utterance as NSString).range(of: String($0)) }
        var placedSentence: String?
        for index in 0..<200 {
            let range = words[index % words.count]
            let output = SpeechFallbackPlayer.SpokenWord(text: utterance, range: range, chapterIndex: 0)
            let placed = mapper.place(output, chapter: chapter, renderedText: rendered)
            placedSentence = placed?.sentence.map { (rendered as NSString).substring(with: $0) }
            XCTAssertEqual(placed?.word.length, range.length)
        }
        XCTAssertEqual(splits, 1, "200 spoken words must split the chapter once")
        XCTAssertEqual(placedSentence, utterance)
    }

    func testSystemVoiceMapperRejectsAnAmbiguousUtterance() {
        let twice = "Same line here. Same line here."
        let chapter = EbookFulltext.Chapter(index: 1, name: "Chapter", text: twice, html: nil, css: nil,
                                            charCount: nil, segments: nil)
        let output = SpeechFallbackPlayer.SpokenWord(text: "Same line here.", range: NSRange(location: 0, length: 4),
                                                     chapterIndex: 0)
        XCTAssertNil(SpokenWordMapper().place(output, chapter: chapter, renderedText: twice))
    }
}

#if os(macOS)
import AppKit

@MainActor
final class MacNarrationPainterTests: XCTestCase {
    func testRepeatedPassageDoesNotRepaintTheChapter() {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        textView.string = "First sentence here. Second sentence follows. Third one closes."
        let painter = MacNarrationPainter()
        let sentence = NSRange(location: 21, length: 24), word = NSRange(location: 21, length: 6)
        for _ in 0..<140 { painter.apply(sentence: sentence, word: word, to: textView) }
        XCTAssertEqual(painter.paintCount, 1, "ten seconds of ticks on one word are one repaint")
        painter.apply(sentence: sentence, word: NSRange(location: 28, length: 8), to: textView)
        XCTAssertEqual(painter.paintCount, 2)
        let manager = textView.layoutManager
        XCTAssertNotNil(manager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 30, effectiveRange: nil))
    }

    func testEditedTextIsPaintedAgain() {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        textView.string = "First sentence here. Second sentence follows."
        let painter = MacNarrationPainter()
        let sentence = NSRange(location: 21, length: 24)
        painter.apply(sentence: sentence, word: nil, to: textView)
        textView.string = "First sentence here. Second sentence follows."
        painter.apply(sentence: sentence, word: nil, to: textView)
        XCTAssertEqual(painter.paintCount, 2, "a replaced text loses its temporary attributes and must be painted again")
    }
}
#endif
