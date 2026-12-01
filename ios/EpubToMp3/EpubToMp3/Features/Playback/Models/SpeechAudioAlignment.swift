import Foundation

/// Measured word boundaries, or a streamed chunk's text anchor, embedded by Rust in the
/// exact MP3 being played. Missing/invalid metadata never becomes a proportional word estimate.
struct SpeechAudioAlignment: Equatable, Sendable {
    struct Word: Codable, Equatable, Sendable {
        let location: Int
        let length: Int
        let start: Double
        let end: Double
        var range: NSRange { NSRange(location: location, length: length) }
    }
    struct Passage: Codable, Equatable, Sendable {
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
        let version: Int
        let sourceOffset: Int
        let sourceLength: Int
        var marks: [Mark]? = nil
    }
    let passages: [Passage]
    var chunk: ChunkAnchor? = nil
    private static let maximumTagBytes = 4 * 1024 * 1024 + 1024
    private static let reader = ConverterFFIAdapter()

    /// Rust parses and validates the tag it wrote.
    init?(tag: Data) {
        guard tag.count <= Self.maximumTagBytes else { return nil }
        passages = Self.reader.speechAlignmentJSON(tag: tag)
            .flatMap { try? JSONDecoder().decode([Passage].self, from: $0) } ?? []
        chunk = Self.reader.chunkAnchorJSON(tag: tag)
            .flatMap { try? JSONDecoder().decode(ChunkAnchor.self, from: $0) }
        guard !passages.isEmpty || chunk != nil else { return nil }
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
