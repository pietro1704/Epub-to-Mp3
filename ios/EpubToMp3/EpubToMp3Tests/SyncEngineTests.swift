import XCTest
@testable import EpubToMp3

final class SyncEngineTests: XCTestCase {

    // MARK: Segment-table mode

    func testWalksRealSegmentTable() {
        let chapter = EbookFulltext.Chapter(
            index: 1, name: "Ch", text: "A. B. C.",
            html: nil, css: nil, charCount: nil,
            segments: [
                EbookFulltext.Segment(id: "s0", text: "A.", startMs: 0,    endMs: 1000),
                EbookFulltext.Segment(id: "s1", text: "B.", startMs: 1000, endMs: 2000),
                EbookFulltext.Segment(id: "s2", text: "C.", startMs: 2000, endMs: 3000),
            ]
        )
        let engine = SyncEngine(wpm: 200)
        engine.load(chapter: chapter, chapterDurationSeconds: 3.0)

        XCTAssertEqual(engine.source, .segments)
        XCTAssertEqual(engine.timing, [
            SyncEngine.TimingEntry(id: "s0", startMs: 0, endMs: 1000),
            SyncEngine.TimingEntry(id: "s1", startMs: 1000, endMs: 2000),
            SyncEngine.TimingEntry(id: "s2", startMs: 2000, endMs: 3000),
        ])
    }

    // MARK: WPM fallback

    func testFallsBackToWPMWhenNoSegments() {
        let chapter = EbookFulltext.Chapter(
            index: 1, name: "Ch",
            text: "Short. Much longer sentence to consume more time.",
            html: nil, css: nil, charCount: nil, segments: nil
        )
        let engine = SyncEngine(wpm: 200)
        engine.load(chapter: chapter, chapterDurationSeconds: 10.0)

        XCTAssertEqual(engine.source, .wpmEstimate)
        XCTAssertEqual(engine.timing.count, 2)
        // Char-proportional split: "Short." is 6 chars; the second
        // sentence is ~43 chars. The longer one should consume more
        // of the 10s budget.
        let firstDur = engine.timing[0].endMs - engine.timing[0].startMs
        let secondDur = engine.timing[1].endMs - engine.timing[1].startMs
        XCTAssertGreaterThan(secondDur, firstDur)
        XCTAssertEqual(engine.timing[1].startMs, engine.timing[0].endMs)
        XCTAssertEqual(engine.timing[1].endMs, 10_000)
    }

    func testWPMEstimateWithoutDurationFallsBackToPureWPM() {
        let chapter = EbookFulltext.Chapter(
            index: 0, name: nil,
            text: "Five words make twenty chars. Another short sentence here.",
            html: nil, css: nil, charCount: nil, segments: nil)
        let engine = SyncEngine(wpm: 200)
        engine.load(chapter: chapter, chapterDurationSeconds: 0)
        XCTAssertEqual(engine.timing.count, 2)
        XCTAssertEqual(engine.timing[0].startMs, 0)
        // Cumulative — second entry must start where first ends.
        XCTAssertEqual(engine.timing[1].startMs, engine.timing[0].endMs)
        // Total duration should be > 0 even without an audio reference.
        XCTAssertGreaterThan(engine.timing.last!.endMs, 0)
    }

    func testLoadAsksConverterCoreForTheChapterTiming() throws {
        var requests: [[String: Any]] = []
        let engine = SyncEngine(wpm: 160) { body in
            requests.append(try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]))
            return Data(#"{"source":"segments","spans":[{"id":"4:0","text":"A.","startChar":0,"endChar":2}],"timing":[{"id":"s9","startMs":0,"endMs":700,"sentenceId":"4:0"}]}"#.utf8)
        }
        let chapter = EbookFulltext.Chapter(
            index: 4, name: nil, text: "A.", html: nil, css: nil, charCount: nil,
            segments: [EbookFulltext.Segment(id: "s9", text: "A.", startMs: 0, endMs: 700)])
        engine.load(chapter: chapter, chapterDurationSeconds: 3)

        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(request["chapterIndex"] as? Int, 4)
        XCTAssertEqual(request["text"] as? String, "A.")
        XCTAssertEqual(request["durationSeconds"] as? Double, 3)
        XCTAssertEqual(request["wpm"] as? Int, 160)
        XCTAssertEqual((request["segments"] as? [[String: Any]])?.first?["id"] as? String, "s9")
        XCTAssertEqual(engine.source, .segments)
        XCTAssertEqual(engine.spans, [SentenceSpan(id: "4:0", text: "A.", startChar: 0, endChar: 2)])
        XCTAssertEqual(engine.timing, [SyncEngine.TimingEntry(id: "s9", startMs: 0, endMs: 700)])
        XCTAssertEqual(engine.readerSentenceID(forTimingID: "s9"), "4:0")
    }

    func testWithoutTheConverterLibraryThereAreNoSentences() {
        struct Unavailable: Error {}
        let engine = SyncEngine { _ in throw Unavailable() }
        let chapter = EbookFulltext.Chapter(
            index: 0, name: nil, text: "One. Two.", html: nil, css: nil, charCount: nil, segments: nil)
        engine.load(chapter: chapter, chapterDurationSeconds: 5)
        XCTAssertEqual(engine.source, .empty)
        XCTAssertTrue(engine.spans.isEmpty)
        XCTAssertTrue(chapter.splitSentences(using: { _ in throw Unavailable() }).isEmpty)
    }

    func testEmptyChapterProducesNoSentence() {
        let chapter = EbookFulltext.Chapter(
            index: 0, name: nil, text: "",
            html: nil, css: nil, charCount: 0, segments: nil
        )
        let engine = SyncEngine()
        engine.load(chapter: chapter, chapterDurationSeconds: 5)
        XCTAssertEqual(engine.source, .empty)
        XCTAssertTrue(engine.timing.isEmpty)
    }

    func testWPMConfigurableForSlowerEngines() {
        let chapter = EbookFulltext.Chapter(
            index: 0, name: nil, text: "Hello world this is a sentence.",
            html: nil, css: nil, charCount: nil, segments: nil)
        let fast = SyncEngine(wpm: 200)
        fast.load(chapter: chapter, chapterDurationSeconds: 0)
        let slow = SyncEngine(wpm: 100) // half-speed (Piper-ish)
        slow.load(chapter: chapter, chapterDurationSeconds: 0)
        XCTAssertGreaterThan(slow.timing.first!.endMs, fast.timing.first!.endMs)
    }
}

// MARK: - Shared sentenceTiming contract

final class SyncEngineSentenceTimingContractTests: XCTestCase {
    /// Runs `crates/converter-core/tests/contracts/sentence_timing.json` through the reader's own
    /// `splitSentences` and `SyncEngine`, so the sentences and timing the reader highlights are
    /// the ones converter-core defines for every client.
    func testReaderSentencesAndTimingMatchTheSharedContract() throws {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let file = root.appendingPathComponent("crates/converter-core/tests/contracts/sentence_timing.json")
        #if os(iOS) && !targetEnvironment(simulator)
        throw XCTSkip("The contract files live in the source checkout")
        #endif
        let contract = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let chapters = try XCTUnwrap((contract["input"] as? [String: Any])?["chapters"] as? [[String: Any]])
        let results = try XCTUnwrap((contract["expected"] as? [String: Any])?["results"] as? [[String: Any]])
        XCTAssertEqual(chapters.count, results.count)
        var checked = 0
        for (request, expected) in zip(chapters, results) {
            // The Apple reader starts narration timing at the chapter start.
            if let offset = request["textOffset"] as? Int, offset > 0 { continue }
            let segments = (request["segments"] as? [[String: Any]])?.map {
                EbookFulltext.Segment(
                    id: $0["id"] as? String, text: $0["text"] as? String ?? "",
                    startMs: $0["startMs"] as? Int, endMs: $0["endMs"] as? Int)
            }
            let chapter = EbookFulltext.Chapter(
                index: try XCTUnwrap(request["chapterIndex"] as? Int), name: nil,
                text: try XCTUnwrap(request["text"] as? String),
                html: nil, css: nil, charCount: nil, segments: segments)
            let engine = SyncEngine(wpm: request["wpm"] as? Int ?? 200)
            engine.load(chapter: chapter, chapterDurationSeconds: (request["durationSeconds"] as? Double) ?? 0)
            func spanJSON(_ span: SentenceSpan) -> NSDictionary {
                ["id": span.id, "text": span.text, "startChar": span.startChar, "endChar": span.endChar]
            }
            let actual: NSDictionary = [
                "source": engine.source.rawValue,
                "spans": engine.spans.map(spanJSON),
                "timing": engine.timing.map { entry -> NSDictionary in
                    ["id": entry.id, "startMs": entry.startMs, "endMs": entry.endMs,
                     "sentenceId": engine.readerSentenceID(forTimingID: entry.id) ?? entry.id]
                },
            ]
            XCTAssertEqual(actual, expected as NSDictionary, "chapter \(request["chapterIndex"] ?? "?")")
            XCTAssertEqual(chapter.splitSentences().map(spanJSON), expected["spans"] as? [NSDictionary])
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
    }
}
