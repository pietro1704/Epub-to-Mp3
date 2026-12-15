import XCTest
@testable import EpubToMp3

/// The follower and the highlight ask for the narrated chunk on every playback tick. A repeated question must not
/// cost a pass over the whole chapter: the macOS reader hands over its text storage's string, which Swift can only
/// compare by normalizing both texts.
final class NarrationTickCostTests: XCTestCase {
    func testRepeatedTicksDoNotScaleWithTheChapter() throws {
        let sentence = "‘I have been so taken up with the thoughts of leaving Bag End,’ said Frodo – at last. "
        let chapter = String(repeating: sentence, count: 4_000)
        let storage = NSTextStorage(string: chapter)
        let anchor = SpeechAudioAlignment.ChunkAnchor(version: 1, sourceOffset: 0,
                                                      sourceLength: sentence.unicodeScalars.count - 1)
        ReaderSpokenTextResolver.resetMemoForTesting()
        func tick() -> NSRange? {
            ReaderSpokenTextResolver.chunkRange(anchor, chapterText: chapter, renderedText: storage.string)
        }
        XCTAssertNotNil(tick())

        // Work, not wall-clock time: a tick that goes back over the chapter recomputes, and the counts show it.
        let first = (match: ReaderSpokenTextResolver.matchComputationCount,
                     chunk: ReaderSpokenTextResolver.chunkComputationCount)
        for _ in 0..<100 { _ = tick() }

        XCTAssertEqual(ReaderSpokenTextResolver.matchComputationCount, first.match,
                       "100 repeated ticks over a \(chapter.utf16.count)-unit chapter")
        XCTAssertEqual(ReaderSpokenTextResolver.chunkComputationCount, first.chunk,
                       "100 repeated ticks over a \(chapter.utf16.count)-unit chapter")
        XCTAssertGreaterThan(first.match + first.chunk, 0, "the first tick must do the work once")
    }

    func testAnEditedPageIsStillNoticed() {
        let anchor = SpeechAudioAlignment.ChunkAnchor(version: 1, sourceOffset: 0, sourceLength: 5)
        ReaderSpokenTextResolver.resetMemoForTesting()
        XCTAssertEqual(ReaderSpokenTextResolver.chunkRange(anchor, chapterText: "Alpha beta", renderedText: "Alpha beta"),
                       NSRange(location: 0, length: 5))
        XCTAssertEqual(ReaderSpokenTextResolver.chunkRange(anchor, chapterText: "Alpha beta", renderedText: "— Alpha beta"),
                       NSRange(location: 2, length: 5))
    }
}
