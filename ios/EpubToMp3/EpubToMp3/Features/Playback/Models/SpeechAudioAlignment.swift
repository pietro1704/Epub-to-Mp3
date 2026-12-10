import Foundation

/// Measured word boundaries, a streamed chunk's text anchor or a chapter file's narration timeline,
/// embedded by Rust in the exact MP3 being played. Missing/invalid metadata never becomes a
/// proportional word estimate.
struct SpeechAudioAlignment: Equatable, Sendable {
    struct Word: Codable, Equatable, Hashable, Sendable {
        let location: Int
        let length: Int
        let start: Double
        let end: Double
        var range: NSRange { NSRange(location: location, length: length) }
    }
    struct Passage: Codable, Equatable, Hashable, Sendable {
        let version: Int
        let text: String
        let words: [Word]
        let audioStart: Double
        let sourceOffset: Int?

        func word(at seconds: Double) -> Word? {
            words.last { seconds >= audioStart + $0.start && seconds < audioStart + $0.end }
        }
    }
    /// Where a streamed chunk starts in the chapter text, in Unicode scalars.
    struct ChunkAnchor: Codable, Equatable, Sendable {
        /// Where a later sentence of the chunk starts, in chapter scalars and item seconds.
        struct Mark: Codable, Equatable, Sendable {
            let sourceOffset: Int
            let audioStart: Double
        }
        /// The footnote a chunk narrates; the range is its body in the chapter text (empty: the reference).
        struct Note: Codable, Equatable, Sendable {
            let number: String
            let sourceStart: Int
            let sourceEnd: Int
        }
        let version: Int
        let sourceOffset: Int
        let sourceLength: Int
        var marks: [Mark]? = nil
        /// Set when the chunk narrates a footnote, which has no text of its own at this point of the
        /// chapter: the range is the text spoken just before it, whose end is held while the note is read.
        var note: Note? = nil
    }
    /// One stretch of a chapter file's audio and the chapter text it speaks.
    struct NarrationSpan: Codable, Equatable, Sendable {
        /// Seconds from the start of the file.
        let audioStart: Double
        /// Seconds of audio, the pause after the speech included; nil when it runs to the end of the file.
        var duration: Double? = nil
        let sourceOffset: Int
        let sourceLength: Int
        /// Sentence starts inside the stretch; their time counts from the start of the stretch.
        var marks: [ChunkAnchor.Mark]? = nil
        var note: ChunkAnchor.Note? = nil
    }
    /// The chunk an item is narrating, the time into it and how long it lasts.
    struct NarratedChunk: Equatable, Sendable {
        let anchor: ChunkAnchor
        let seconds: Double
        let duration: Double
    }
    let passages: [Passage]
    var chunk: ChunkAnchor? = nil
    /// Which text each stretch of the item speaks, in playing order. A streamed chunk is a single stretch.
    var timeline: [NarrationSpan]? = nil
    private static let maximumTagBytes = 4 * 1024 * 1024 + 1024
    private static let reader = ConverterFFIAdapter.shared

    init(passages: [Passage] = [], chunk: ChunkAnchor? = nil, timeline: [NarrationSpan]? = nil) {
        self.passages = passages
        self.chunk = chunk
        self.timeline = timeline
    }

    /// Rust parses and validates the tag it wrote.
    init?(tag: Data) {
        guard tag.count <= Self.maximumTagBytes else { return nil }
        passages = Self.reader.speechAlignmentJSON(tag: tag)
            .flatMap { try? JSONDecoder().decode([Passage].self, from: $0) } ?? []
        chunk = Self.reader.chunkAnchorJSON(tag: tag)
            .flatMap { try? JSONDecoder().decode(ChunkAnchor.self, from: $0) }
        timeline = Self.reader.narrationTimelineJSON(tag: tag)
            .flatMap { try? JSONDecoder().decode(Timeline.self, from: $0) }?.spans
        guard !passages.isEmpty || chunk != nil || timeline != nil else { return nil }
    }

    private struct Timeline: Decodable {
        let spans: [NarrationSpan]
    }

    static func read(from url: URL) -> Self? {
        guard url.isFileURL, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 10), header.count == 10,
              header.prefix(3) == Data("ID3".utf8), header[6..<10].allSatisfy({ $0 < 128 }) else { return nil }
        let count = header[6..<10].reduce(0) { $0 * 128 + Int($1) }
        guard count <= maximumTagBytes - 10,
              let body = try? file.read(upToCount: count), body.count == count else { return nil }
        return Self(tag: header + body)
    }

    /// The text the item is narrating at `itemSeconds`, when the audio says so without measured words.
    /// Each stretch is timed by its own audio, so a pause, a narrated note or a file that starts in the
    /// middle of the chapter never shifts the text after it.
    func narratedChunk(itemSeconds: Double, itemDuration: Double) -> NarratedChunk? {
        guard let timeline, !timeline.isEmpty else {
            return chunk.map { NarratedChunk(anchor: $0, seconds: itemSeconds, duration: itemDuration) }
        }
        guard itemSeconds.isFinite, let span = timeline.last(where: { $0.audioStart <= itemSeconds }) else { return nil }
        let duration = span.duration ?? itemDuration - span.audioStart
        let anchor = ChunkAnchor(version: 1, sourceOffset: span.sourceOffset, sourceLength: span.sourceLength,
                                 marks: span.marks, note: span.note)
        // Between two stretches the end of the first is held.
        return NarratedChunk(anchor: anchor, seconds: min(itemSeconds - span.audioStart, duration), duration: duration)
    }

    /// The last measured word that has started: still the position during a pause.
    func startedWord(by seconds: Double) -> (passage: Passage, word: Word)? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        for passage in passages.reversed() where passage.audioStart <= seconds {
            if let word = passage.words.last(where: { passage.audioStart + $0.start <= seconds }) { return (passage, word) }
        }
        return nil
    }

    func spokenWord(at seconds: Double) -> (passage: Passage, word: Word)? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        for passage in passages.reversed() where passage.audioStart <= seconds {
            if let word = passage.word(at: seconds) { return (passage, word) }
        }
        return nil
    }
}
