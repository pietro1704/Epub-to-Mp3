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
        let engine = SyncEngine(wpm: 200)
        let spans = [
            SentenceSpan(id: "0", text: "Five words make twenty chars.", startChar: 0, endChar: 29),
            SentenceSpan(id: "1", text: "Another short sentence here.",   startChar: 30, endChar: 58),
        ]
        let timing = engine.estimateTiming(spans: spans, durationSeconds: 0)
        XCTAssertEqual(timing.count, 2)
        XCTAssertEqual(timing[0].startMs, 0)
        // Cumulative — second entry must start where first ends.
        XCTAssertEqual(timing[1].startMs, timing[0].endMs)
        // Total duration should be > 0 even without an audio reference.
        XCTAssertGreaterThan(timing.last!.endMs, 0)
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
        let engine = SyncEngine(wpm: 100) // half-speed (Piper-ish)
        let spans = [
            SentenceSpan(id: "0", text: "Hello world this is a sentence.", startChar: 0, endChar: 33)
        ]
        let fast = SyncEngine(wpm: 200).estimateTiming(spans: spans, durationSeconds: 0)
        let slow = engine.estimateTiming(spans: spans, durationSeconds: 0)
        XCTAssertGreaterThan(slow.first!.endMs, fast.first!.endMs)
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
