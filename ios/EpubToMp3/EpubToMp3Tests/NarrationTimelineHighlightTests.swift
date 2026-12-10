#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// HIGHLIGHT-AUDIO-SYNC-ROOT-CAUSE: the reader highlights the sentence being heard because the
/// chapter file says which text each stretch of its audio speaks. The length of the chapter and
/// its clock never place the highlight when the audio carries that. Synthetic text only.
@MainActor
final class NarrationTimelineHighlightTests: XCTestCase {
    private typealias Alignment = SpeechAudioAlignment
    private typealias Stretch = (text: String, seconds: Double, note: String?)

    private static let paragraphs = [
        "The harbor 🌊 opens at dawn. Gulls wait on the old pier.",
        "A ferry leaves for the island every hour. Its bell rings twice.",
        "Nets dry along the wall in the afternoon sun. Children count the boats.",
        "Lamps come on along the quay at dusk. The last ferry returns in silence.",
    ]
    private static let chapter = paragraphs.joined(separator: "\n\n")
    /// Paragraphs read at uneven speeds: 10 s, 2 s, 2 s and 10 s.
    private static let uneven: [Stretch] = [(paragraphs[0], 10, nil), (paragraphs[1], 2, nil),
                                            (paragraphs[2], 2, nil), (paragraphs[3], 10, nil)]

    /// A reader showing one chapter while a file of its audio plays.
    @MainActor
    private struct Reader {
        let player: AudioPlayer
        let textView: UITextView
        let manager: ReaderPlaybackLayoutManager
        let paint: ReaderAudioHighlightPresentation
        let item = NSObject()

        /// The sentence highlighted once `seconds` of a file lasting `duration` seconds are heard.
        /// `chapterClock` is the chapter-wide position, when it differs from the file's own.
        func heard(_ seconds: Double, of duration: Double, _ alignment: Alignment,
                   chapterClock: (seconds: Double, duration: Double)? = nil) -> String? {
            for step in [-0.25, 0] {
                player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: seconds + step,
                    isOutputting: true,
                    position: .init(chapterIndex: 1, seconds: chapterClock?.seconds ?? seconds + step,
                        duration: chapterClock?.duration ?? duration, sentenceID: nil,
                        itemSeconds: seconds + step, itemDuration: duration, alignment: alignment))
            }
            return manager.activeSentenceRange.map { (textView.text as NSString).substring(with: $0) }
        }

        /// A seek: nothing of the new position has been heard yet.
        func seek() { player.playbackClock.audioOutput.clear() }
    }

    /// `rendered` is the page when it differs from the chapter text; `textOffset` is where the file starts.
    private func showing(_ text: String, rendered: String? = nil, textOffset: Int = 0, html: String? = nil) throws -> Reader {
        let id = "timeline-highlight-fixture"
        let suite = "timeline-highlight-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defaults.set(id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        defaults.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"\(id)","state":"finished","chapterIndexBase":1,"chapterProgress":[
                {"index":1,"status":"completed","downloadUrl":"file:///tmp/timeline-highlight.mp3",
                 "textOffset":\(textOffset)}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
        XCTAssertTrue(player.isPlaybackForReaderBook(id))
        let document = ReaderBookDocument(book: BookEntity(id: id, title: "Fixture", bookmark: Data(),
            displayFilename: "fixture.epub", addedAt: Date(), fileType: .epub))
        let chapter = EbookFulltext.Chapter(index: 1, name: "Chapter", text: text, html: html, css: nil,
            charCount: nil, segments: nil)
        document.fulltext = EbookFulltext(jobId: id, bookTitle: nil, bookAuthor: nil, chapters: [chapter])
        let textView = ReaderTextViewFactory.make()
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        let manager = try XCTUnwrap(textView.layoutManager as? ReaderPlaybackLayoutManager)
        textView.attributedText = NSAttributedString(string: rendered ?? text)
        let settings = AppSettings(defaults: defaults)
        settings.readerAudioTrackingEnabled = true
        let paint = ReaderAudioHighlightPresentation(document: document, player: player, textView: textView,
            settings: settings)
        paint.observe()
        addTeardownBlock { @MainActor in paint.stop() }
        return Reader(player: player, textView: textView, manager: manager, paint: paint)
    }

    /// Where `text` starts in `chapter`, in Unicode scalars as converter-core counts them.
    private func offset(of text: String, in chapter: String) throws -> Int {
        let found = try XCTUnwrap(chapter.range(of: text), "\(text) is not in the chapter")
        return chapter.unicodeScalars.distance(from: chapter.unicodeScalars.startIndex, to: found.lowerBound)
    }

    /// A file whose stretches follow one another, and its duration. A note stretch holds its `text`.
    private func narrated(_ chapter: String, _ stretches: [Stretch]) throws -> (timing: Alignment, seconds: Double) {
        var start = 0.0
        var spans: [Alignment.NarrationSpan] = []
        for stretch in stretches {
            let note = stretch.note.map { Alignment.ChunkAnchor.Note(number: $0, sourceStart: 0, sourceEnd: 0) }
            spans.append(.init(audioStart: start, duration: stretch.seconds,
                sourceOffset: try offset(of: stretch.text, in: chapter),
                sourceLength: stretch.text.unicodeScalars.count, note: note))
            start += stretch.seconds
        }
        return (Alignment(timeline: spans), start)
    }

    /// Root cause 1: a file that starts at the third paragraph was timed as if it were the whole chapter.
    func testPlayingFromTheThirdParagraphHighlightsTheThirdParagraph() throws {
        let paragraphs = Self.paragraphs
        let reader = try showing(Self.chapter, textOffset: offset(of: paragraphs[2], in: Self.chapter))
        let file = try narrated(Self.chapter, [(paragraphs[2], 6, nil), (paragraphs[3], 6, nil)])
        XCTAssertEqual(reader.heard(1, of: file.seconds, file.timing), "Nets dry along the wall in the afternoon sun.")
        XCTAssertEqual(reader.heard(5, of: file.seconds, file.timing), "Children count the boats.")
        XCTAssertEqual(reader.heard(7, of: file.seconds, file.timing), "Lamps come on along the quay at dusk.")
    }

    /// Root cause 1: the highlight enters each paragraph when its audio starts, however fast it is read.
    func testTheHighlightCrossesParagraphBoundariesWithTheAudio() throws {
        let reader = try showing(Self.chapter)
        let file = try narrated(Self.chapter, Self.uneven)
        XCTAssertEqual(reader.heard(9, of: file.seconds, file.timing), "Gulls wait on the old pier.")
        XCTAssertEqual(reader.heard(10.5, of: file.seconds, file.timing), "A ferry leaves for the island every hour.")
        XCTAssertEqual(reader.heard(12.4, of: file.seconds, file.timing), "Nets dry along the wall in the afternoon sun.")
        XCTAssertEqual(reader.heard(13.9, of: file.seconds, file.timing), "Children count the boats.")
        XCTAssertEqual(reader.heard(14.5, of: file.seconds, file.timing), "Lamps come on along the quay at dusk.")
    }

    func testEPUBNarrationHighlightsTheBodyWithoutSweepingUpItsHeadings() throws {
        let sentence = "Que respondeu o Prof. Silva ao aviso?"
        let html = """
            <html><head><title>document-42</title></head><body>
            <h1>Crônicas 👋🏽</h1><p>Ana de Souza</p><h3>Introdução</h3>
            <p>Que respondeu o Prof. <em>Silva</em> ao aviso? Nada.</p>
            </body></html>
            """
        let rawReaderText = "document-42\nCrônicas 👋🏽\n\nAna de Souza\n\nIntrodução\n Que respondeu o Prof. Silva ao aviso? Nada."
        let rendered = "Crônicas 👋🏽\nAna de Souza\nIntrodução\n\(sentence) Nada."
        let narration = "Crônicas 👋🏽 Ana de Souza Introdução \(sentence) Nada."
        let reader = try showing(rawReaderText, rendered: rendered, html: html)
        let file = try narrated(narration, [("Crônicas 👋🏽", 1, nil), ("Ana de Souza", 1, nil),
                                            ("Introdução", 1, nil), (sentence, 3, nil), ("Nada.", 1, nil)])

        XCTAssertEqual(reader.heard(1.5, of: file.seconds, file.timing), "Ana de Souza")
        XCTAssertEqual(reader.heard(2.5, of: file.seconds, file.timing), "Introdução")
        XCTAssertEqual(reader.heard(3.5, of: file.seconds, file.timing), sentence)
        XCTAssertEqual(reader.heard(5.9, of: file.seconds, file.timing), sentence)
        XCTAssertEqual(reader.heard(6.1, of: file.seconds, file.timing), "Nada.")
    }

    func testRepeatedEPUBPassageKeepsItsOccurrenceWhenTheReaderTextIsRebuilt() throws {
        let sentence = "Espere pelo trem."
        let html = "<body><h1>Estação</h1><p>\(sentence)</p><p>Pátio 👋🏽</p><p>\(sentence)</p></body>"
        let rendered = "Estação\n\(sentence)\nPátio 👋🏽\n\(sentence)"
        let reader = try showing("unspoken-epub-title\n\(rendered)", rendered: rendered, html: html)
        let alignment = Alignment(chunk: .init(version: 1,
            sourceOffset: "Estação \(sentence) Pátio 👋🏽 ".unicodeScalars.count,
            sourceLength: sentence.unicodeScalars.count))

        XCTAssertEqual(reader.heard(1, of: 3, alignment), sentence)
        XCTAssertEqual(reader.manager.activeSentenceRange, (rendered as NSString).range(of: sentence, options: .backwards))

        let rebuilt = rendered.replacingOccurrences(of: "Pátio 👋🏽\n", with: "Pátio 👋🏽\n\n\n")
        reader.textView.attributedText = NSAttributedString(string: rebuilt)
        XCTAssertEqual(reader.heard(1.5, of: 3, alignment), sentence)
        XCTAssertEqual(reader.manager.activeSentenceRange, (rebuilt as NSString).range(of: sentence, options: .backwards))

        reader.seek()
        XCTAssertNil(reader.manager.activeSentenceRange)
        let first = Alignment(chunk: .init(version: 1, sourceOffset: "Estação ".unicodeScalars.count,
                                          sourceLength: sentence.unicodeScalars.count))
        XCTAssertEqual(reader.heard(1, of: 3, first), sentence)
        XCTAssertEqual(reader.manager.activeSentenceRange, (rebuilt as NSString).range(of: sentence))
    }

    /// Root causes 2 and 5: a narrated footnote holds the sentence it annotates, and the text after it,
    /// label included, is highlighted when its own audio starts.
    func testANarratedFootnoteHoldsItsSentenceAndTheTextAfterItKeepsItsPlace() throws {
        let paragraphs = Self.paragraphs
        let annotated = "A ferry leaves for the island every hour."
        // The chapter text puts a space before the note label; the page glues it to the sentence.
        let labelled = "\(annotated) 1 Its bell rings twice."
        let chapter = [paragraphs[0], labelled, paragraphs[2], paragraphs[3]].joined(separator: "\n\n")
        let reader = try showing(chapter, rendered: chapter.replacingOccurrences(of: "hour. 1", with: "hour.1"))
        let file = try narrated(chapter, [(paragraphs[0], 6, nil), ("\(annotated) 1", 3, nil), (annotated, 12, "1"),
                                          ("Its bell rings twice.", 2, nil), (paragraphs[2], 6, nil),
                                          (paragraphs[3], 6, nil)])
        XCTAssertEqual(reader.heard(8, of: file.seconds, file.timing), annotated)
        for seconds in [10, 15, 20.5] {
            XCTAssertEqual(reader.heard(seconds, of: file.seconds, file.timing), annotated,
                           "The note is being read at \(seconds) s")
        }
        XCTAssertEqual(reader.heard(22, of: file.seconds, file.timing), "1 Its bell rings twice.")
        XCTAssertEqual(reader.heard(24, of: file.seconds, file.timing), "Nets dry along the wall in the afternoon sun.")
        XCTAssertEqual(reader.heard(30, of: file.seconds, file.timing), "Lamps come on along the quay at dusk.")
    }

    /// Root causes 1 and 2: the pause after a heading and a note body that is on the page but never
    /// narrated do not move the highlight off the text being heard.
    func testAHeadingPauseAndASkippedNoteBodyNeverShiftTheHighlight() throws {
        let paragraphs = Self.paragraphs
        let chapter = ["Harbor notes", paragraphs[0], "[1] This note body is never narrated here.",
                       paragraphs[1]].joined(separator: "\n\n")
        let reader = try showing(chapter)
        let file = try narrated(chapter, [("Harbor notes", 3, nil), (paragraphs[0], 6, nil), (paragraphs[1], 6, nil)])
        // A heading has no full stop, so the reader shows it as one passage with the first sentence.
        let opening = "Harbor notes\n\nThe harbor 🌊 opens at dawn."
        XCTAssertEqual(reader.heard(1, of: file.seconds, file.timing), opening)
        XCTAssertEqual(reader.heard(4, of: file.seconds, file.timing), opening)
        XCTAssertEqual(reader.heard(8.5, of: file.seconds, file.timing), "Gulls wait on the old pier.")
        XCTAssertEqual(reader.heard(9.5, of: file.seconds, file.timing), "A ferry leaves for the island every hour.")
        XCTAssertEqual(reader.heard(14.5, of: file.seconds, file.timing), "Its bell rings twice.")
    }

    /// Root cause 1: after a seek the highlight is the text heard at the new position, forwards and backwards.
    func testSeekingToTheMiddleOfTheChapterHighlightsTheTextHeardThere() throws {
        let reader = try showing(Self.chapter)
        let file = try narrated(Self.chapter, Self.uneven)
        XCTAssertEqual(reader.heard(1, of: file.seconds, file.timing), "The harbor 🌊 opens at dawn.")
        reader.seek()
        XCTAssertEqual(reader.heard(20, of: file.seconds, file.timing), "The last ferry returns in silence.")
        reader.seek()
        XCTAssertEqual(reader.heard(11, of: file.seconds, file.timing), "A ferry leaves for the island every hour.")
    }

    /// Root cause 1: the reader position that follows the audio comes from the same timeline.
    func testTheReaderPositionOfAFileFromTheThirdParagraphIsInsideThatParagraph() throws {
        let paragraphs = Self.paragraphs
        let reader = try showing(Self.chapter, textOffset: offset(of: paragraphs[2], in: Self.chapter))
        let file = try narrated(Self.chapter, [(paragraphs[2], 6, nil), (paragraphs[3], 6, nil)])
        _ = reader.heard(1, of: file.seconds, file.timing)
        let position = ReaderPlaybackLocation(player: reader.player)?
            .confirmedCharacterOffset(chapterText: Self.chapter, renderedText: Self.chapter)
        let sentence = (Self.chapter as NSString).range(of: "Nets dry along the wall in the afternoon sun.")
        XCTAssertEqual(position.map { NSLocationInRange($0, sentence) }, true,
                       "The audio itself says where it is: \(String(describing: position)) is not in \(sentence)")
    }

    /// Root cause 4: a sentence the page shows with a picture inside is still the one highlighted while
    /// it is heard, instead of the highlight staying on the sentence before it.
    func testASentenceWithAPictureInsideIsHighlightedWhileItIsHeard() throws {
        let text = "Alpha walks home. Beta paints a door. Gamma sings alone."
        let rendered = "Alpha walks home. Beta paints \u{FFFC} a door. Gamma sings alone."
        let reader = try showing(text, rendered: rendered)
        let chunk = Alignment(chunk: .init(version: 1, sourceOffset: 0, sourceLength: text.unicodeScalars.count))
        XCTAssertEqual(reader.heard(4.5, of: 9, chunk), "Beta paints \u{FFFC} a door.")
        XCTAssertEqual(reader.heard(8, of: 9, chunk), "Gamma sings alone.")
    }

    /// Root cause 3: when the page shows something the narrated text does not have, the highlight still
    /// follows the audio's own text range and never falls back to the chapter clock.
    func testAChunkThePageShowsDifferentlyNeverFallsBackToTheChapterClock() throws {
        let text = "Alpha walks home. Beta paints a door. Gamma sings alone. Delta counts the stars."
        let rendered = text.replacingOccurrences(of: "door. Gamma", with: "door. ★ Gamma")
        let reader = try showing(text, rendered: rendered)
        let spoken = "Beta paints a door. Gamma sings alone."
        let chunk = Alignment(chunk: .init(version: 1, sourceOffset: try offset(of: spoken, in: text),
                                           sourceLength: spoken.unicodeScalars.count))
        // The chapter clock still points at the first sentence.
        XCTAssertEqual(reader.heard(3, of: 4, chunk, chapterClock: (seconds: 1, duration: 40)), "Gamma sings alone.")
    }

    /// The timeline converter-core writes in the leading tag of a chapter file, read through the FFI.
    func testTheTimelineOfAChapterFileIsReadFromItsTag() throws {
        let json = #"{"version":1,"spans":["#
            + #"{"audioStart":0.0,"duration":4.0,"sourceOffset":0,"sourceLength":5},"#
            + #"{"audioStart":4.0,"duration":2.5,"sourceOffset":0,"sourceLength":5,"#
            + #""note":{"number":"1","sourceStart":9,"sourceEnd":12}},"#
            + #"{"audioStart":6.5,"sourceOffset":6,"sourceLength":4,"marks":[{"sourceOffset":8,"audioStart":1.5}]}]}"#
        let payload = Data("epubtomp3.narration-timeline\0".utf8) + Data(json.utf8)
        var frame = Data("PRIV".utf8) + Data([0, 0, UInt8(payload.count >> 8), UInt8(payload.count & 255), 0, 0])
        frame.append(payload)
        let n = frame.count
        let tag = Data([73, 68, 51, 3, 0, 0, UInt8((n >> 21) & 127), UInt8((n >> 14) & 127),
                        UInt8((n >> 7) & 127), UInt8(n & 127)]) + frame
        let expected: [Alignment.NarrationSpan] = [
            .init(audioStart: 0, duration: 4, sourceOffset: 0, sourceLength: 5),
            .init(audioStart: 4, duration: 2.5, sourceOffset: 0, sourceLength: 5,
                  note: .init(number: "1", sourceStart: 9, sourceEnd: 12)),
            .init(audioStart: 6.5, sourceOffset: 6, sourceLength: 4, marks: [.init(sourceOffset: 8, audioStart: 1.5)]),
        ]
        XCTAssertEqual(Alignment(tag: tag)?.timeline, expected)
    }

    /// Each stretch is timed by its own audio; a gap between two stretches holds the end of the first.
    func testTheNarratedChunkIsTheStretchBeingHeard() {
        let first = Alignment.NarrationSpan(audioStart: 0, duration: 4, sourceOffset: 0, sourceLength: 5)
        let last = Alignment.NarrationSpan(audioStart: 6, sourceOffset: 6, sourceLength: 4)
        let timing = Alignment(timeline: [first, last])
        let opening = Alignment.ChunkAnchor(version: 1, sourceOffset: 0, sourceLength: 5)
        let ending = Alignment.ChunkAnchor(version: 1, sourceOffset: 6, sourceLength: 4)
        XCTAssertEqual(timing.narratedChunk(itemSeconds: 1, itemDuration: 10),
                       Alignment.NarratedChunk(anchor: opening, seconds: 1, duration: 4))
        XCTAssertEqual(timing.narratedChunk(itemSeconds: 5, itemDuration: 10),
                       Alignment.NarratedChunk(anchor: opening, seconds: 4, duration: 4))
        // The last stretch of a file made of one segment runs to the end of the file.
        XCTAssertEqual(timing.narratedChunk(itemSeconds: 8, itemDuration: 10),
                       Alignment.NarratedChunk(anchor: ending, seconds: 2, duration: 4))
    }
}
#endif
