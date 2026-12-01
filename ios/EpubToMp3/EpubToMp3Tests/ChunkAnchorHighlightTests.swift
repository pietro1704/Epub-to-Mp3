import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// HIGHLIGHT-ESTIMATE-ANCHORS: without measured words the highlight restarts at each streamed
/// chunk and advances at that chunk's own speed.
final class ChunkAnchorHighlightTests: XCTestCase {
    /// A chunk tag as converter-core writes it.
    private func tag(sourceOffset: Int, sourceLength: Int, marks: String? = nil) -> Data {
        let extra = marks.map { #","marks":[\#($0)]"# } ?? ""
        let payload = Data("epubtomp3.chunk-anchor\0".utf8)
            + Data(#"{"version":1,"sourceOffset":\#(sourceOffset),"sourceLength":\#(sourceLength)\#(extra)}"#.utf8)
        var frame = Data("PRIV".utf8) + Data([0, 0, UInt8(payload.count >> 8), UInt8(payload.count & 255), 0, 0])
        frame.append(payload)
        let n = frame.count
        return Data([73, 68, 51, 3, 0, 0, UInt8((n >> 21) & 127), UInt8((n >> 14) & 127),
                     UInt8((n >> 7) & 127), UInt8(n & 127)]) + frame
    }

    func testEstimateStaysWithin300MillisecondsToTheEndOfA100SecondPage() throws {
        #if APP_FOUNDATION_HOST_TESTS
        try XCTSkipIf(ProcessInfo.processInfo.environment["EPUB2MP3_CONVERTER_FFI_DYLIB"] == nil,
                      "Needs the Rust dylib")
        #endif
        // Three chunks of equal text, read at different speeds; 99.6 s like a real measured page.
        let durations = [36.0, 30.1, 33.5]
        let chunks = (0..<3).map { chunk in
            (0..<10).map { "Frase \($0) do trecho \(chunk) segue calma pelo vale verde." }.joined(separator: " ")
        }
        let text = chunks.joined(separator: " ")
        // The rendered page differs in whitespace from the source text.
        let rendered = "Título\n\n" + text.replacingOccurrences(of: ". ", with: ".\n")
        var worst = 0.0
        var offset = 0
        for (chunk, duration) in zip(chunks, durations) {
            let length = chunk.unicodeScalars.count
            let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: tag(sourceOffset: offset, sourceLength: length)),
                                          "A tag with only an anchor must be read")
            let anchor = try XCTUnwrap(alignment.chunk)
            XCTAssertNil(alignment.spokenWord(at: 1), "An anchor never identifies a word")
            let range = try XCTUnwrap(ReaderSpokenTextResolver.chunkRange(anchor, chapterText: text,
                                                                          renderedText: rendered))
            var searched = 0
            while let match = chunk.range(of: "Frase", range: chunk.index(chunk.startIndex, offsetBy: searched)..<chunk.endIndex) {
                let start = chunk.distance(from: chunk.startIndex, to: match.lowerBound)
                searched = start + 1
                let spokenAt = duration * Double(start) / Double(length)
                let sentence = (rendered as NSString).range(of: String(chunk[match.lowerBound...].prefix { $0 != "." }))
                // The first 10 ms step at which the estimate has reached this sentence.
                let reached = try XCTUnwrap(stride(from: 0.0, through: duration, by: 0.01).first { seconds in
                    (ReaderSpokenTextResolver.location(in: range, itemSeconds: seconds, itemDuration: duration) ?? -1)
                        >= sentence.location
                })
                worst = max(worst, abs(reached - spokenAt))
            }
            offset += length + 1
        }
        XCTAssertLessThan(worst, 0.3, "worst sentence-start error: \(worst) s")
        XCTAssertNil(ReaderSpokenTextResolver.location(in: NSRange(location: 0, length: 10),
                                                       itemSeconds: 1, itemDuration: .nan))
    }

    /// The narration joins blocks with a space; the page separates them with line breaks.
    func testChunkAcrossAHeadingAndParagraphsCoversThemAll() throws {
        #if APP_FOUNDATION_HOST_TESTS
        try XCTSkipIf(ProcessInfo.processInfo.environment["EPUB2MP3_CONVERTER_FFI_DYLIB"] == nil,
                      "Needs the Rust dylib")
        #endif
        let text = "Capítulo 1 Um dia calmo. Outra frase."
        let rendered = "Capítulo 1\n\nUm dia calmo.\u{2029}Outra frase."
        let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: tag(sourceOffset: 0,
            sourceLength: text.unicodeScalars.count)))
        XCTAssertEqual(ReaderSpokenTextResolver.chunkRange(try XCTUnwrap(alignment.chunk), chapterText: text,
                                                           renderedText: rendered),
                       NSRange(location: 0, length: rendered.utf16.count))
    }

    /// Sentence marks: sentences read at uneven speeds are reached when they are heard, and a
    /// missing mark only leaves its neighbours to the estimate.
    func testSentenceMarksPlaceEachMarkedSentenceWithin300Milliseconds() throws {
        #if APP_FOUNDATION_HOST_TESTS
        try XCTSkipIf(ProcessInfo.processInfo.environment["EPUB2MP3_CONVERTER_FFI_DYLIB"] == nil,
                      "Needs the Rust dylib")
        #endif
        // An accented, astral-plane prefix keeps scalar and UTF-16 offsets apart.
        let prefix = "Prólogo 𝄞 breve. "
        let sentences = (0..<8).map { "Frase número \($0) segue calma pelo vale." }
        let chunk = sentences.joined(separator: " ")
        let text = prefix + chunk
        let rendered = "Título\n\n" + text.replacingOccurrences(of: ". ", with: ".\n")
        // Every other sentence takes three times as long.
        var starts: [Double] = []
        var clock = 0.0
        for index in sentences.indices {
            starts.append(clock)
            clock += index.isMultiple(of: 2) ? 9 : 3
        }
        let offsets = sentences.map {
            text.unicodeScalars.distance(from: text.startIndex,
                                         to: text.range(of: $0)!.lowerBound)
        }
        let marked = [1, 2, 3, 5, 6, 7]
        let marks = marked.map { #"{"sourceOffset":\#(offsets[$0]),"audioStart":\#(starts[$0])}"# }
            .joined(separator: ",")
        let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: tag(sourceOffset: offsets[0],
            sourceLength: chunk.unicodeScalars.count, marks: marks)))
        let timeline = try XCTUnwrap(ReaderSpokenTextResolver.chunkTimeline(try XCTUnwrap(alignment.chunk),
            chapterText: text, renderedText: rendered))
        var worst = 0.0
        for index in marked {
            let sentence = (rendered as NSString).range(of: sentences[index])
            let reached = try XCTUnwrap(stride(from: 0.0, through: clock, by: 0.01).first { seconds in
                (timeline.location(itemSeconds: seconds, itemDuration: clock) ?? -1) >= sentence.location
            })
            worst = max(worst, abs(reached - starts[index]))
        }
        XCTAssertLessThan(worst, 0.3, "worst marked sentence-start error: \(worst) s")
        XCTAssertEqual(timeline.location(itemSeconds: clock + 5, itemDuration: clock),
                       NSMaxRange(timeline.range) - 1)
    }

    #if !APP_FOUNDATION_HOST_TESTS
    /// IOS-FOLLOW-TURNS-PAGE-TOO-EARLY: the page follows the audio being heard. A streamed chunk without
    /// measured words places it inside that chunk, not by the progress of a partly produced chapter.
    @MainActor
    func testFollowPositionStaysInsideTheChunkBeingHeard() throws {
        let chunk = (0..<10).map { "Frase \($0) do trecho segue calma pelo vale verde." }.joined(separator: " ")
        let text = chunk + " " + chunk.replacingOccurrences(of: "trecho", with: "resto")
        let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: tag(sourceOffset: 0,
            sourceLength: chunk.unicodeScalars.count)))
        let offset = try followOffset(text: text, alignment: alignment, itemSeconds: 0.5)
        XCTAssertLessThan(offset, chunk.utf16.count / 10, "0.5 s into a 10 s chunk is still near its start")
    }

    /// A pause between two measured words keeps the follow position on the word already spoken.
    @MainActor
    func testFollowPositionStaysOnTheSpokenWordDuringAPause() throws {
        let text = "Primeira palavra. " + String(repeating: "Depois vem muito mais texto. ", count: 20)
        let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: SpeechAudioAlignmentTests.tag(
            #"[{"version":1,"text":"Primeira palavra.","audioStart":0,"sourceOffset":0,"words":[{"location":0,"length":8,"start":0,"end":1},{"location":9,"length":7,"start":5,"end":6}]}]"#)))
        XCTAssertEqual(try followOffset(text: text, alignment: alignment, itemSeconds: 3), 0)
    }

    /// Between two audio items nothing has been heard yet. A chapter-wide estimate there can name another
    /// page, and the follower would turn to it at every chunk boundary.
    @MainActor
    func testNoReaderPositionIsGuessedBetweenTwoAudioItems() throws {
        let suite = "between-items-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        // A chapter of the running book is known, so a position can be guessed from the chapter clock.
        let snapshot = try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId": "between-items", "state": "finished", "chapterProgress": [
                {"index": 0, "name": "Chapter", "status": "completed",
                 "downloadUrl": "file:///tmp/between-items.mp3"}]}
            """.utf8))
        player.setSnapshot(snapshot)
        player.services.observation.publishCurrentChapter()
        let first = NSObject()
        let second = NSObject()
        func tick(_ item: NSObject, _ seconds: Double) {
            player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: seconds, isOutputting: true,
                position: .init(chapterIndex: 0, seconds: 9, duration: 10, sentenceID: nil,
                    itemSeconds: seconds, itemDuration: 10))
        }
        tick(first, 1)
        tick(first, 1.1)
        XCTAssertNotNil(ReaderPlaybackLocation(player: player))
        tick(second, 0)
        XCTAssertNil(ReaderPlaybackLocation(player: player), "The new item has not been heard yet")
        tick(second, 0.1)
        XCTAssertNotNil(ReaderPlaybackLocation(player: player))
    }

    /// The follow position for a sample whose chapter clock is already near its (partial) end.
    @MainActor
    private func followOffset(text: String, alignment: SpeechAudioAlignment, itemSeconds: Double) throws -> Int {
        let suite = "follow-position-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let item = NSObject()
        for step in [-0.1, 0] {
            player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: 9 + step, isOutputting: true,
                position: .init(chapterIndex: 0, seconds: 9 + step, duration: 10, sentenceID: nil,
                    itemSeconds: itemSeconds + step, itemDuration: 10, alignment: alignment))
        }
        return try XCTUnwrap(ReaderPlaybackLocation(player: player))
            .characterOffset(chapterText: text, renderedText: text)
    }
    #endif
}
