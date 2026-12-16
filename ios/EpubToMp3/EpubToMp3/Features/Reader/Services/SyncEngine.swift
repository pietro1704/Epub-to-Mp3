import Foundation

/// Builds a chapter's sentence timing table: sentence ids in the source text
/// with their audio boundaries relative to chapter start.
///
/// The spans and the table come from converter-core
/// (`converter_sentence_timing_json_v1`), shared with every client: the
/// backend `chapter.segments[]` when every segment carries `startMs`/`endMs`,
/// otherwise the chapter duration spread over the sentences by length (or a
/// words-per-minute estimate, default 200, when the duration is unknown).
///
/// The table is built once on chapter load. Readers look the playback
/// position up in `timing` themselves (`ReaderAudioHighlightPresentation`,
/// `PDFNarrationHighlight`) and translate ids with `readerSentenceID`.
/// `SyncEngine` is pure logic, with no AVFoundation or UI framework.
final class SyncEngine: @unchecked Sendable {

    /// Sentence-level entry in the lookup table, with absolute ms
    /// boundaries relative to chapter start.
    struct TimingEntry: Equatable {
        let id: String
        let startMs: Int
        let endMs: Int
    }

    enum TimingSource: String, Equatable {
        /// Real per-segment timestamps from the backend.
        case segments
        /// Words-per-minute estimation (no segment metadata available).
        case wpmEstimate
        /// Empty chapter — no sentences to highlight.
        case empty
    }

    /// The `converter_sentence_timing_json_v1` call: request JSON in, response JSON out.
    typealias TimingJSON = (Data) throws -> Data

    /// The embedded converter-ffi. Swift keeps no copy of the splitter or the estimate:
    /// when the converter library cannot answer, the chapter has no sentences.
    static let embeddedTiming: TimingJSON = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.sentenceTimingJSON(request: $0) }
    }()

    // MARK: Configuration

    /// Narration speed used when the chapter duration is unknown; converter-core
    /// raises it to its minimum of 60.
    let wpm: Int
    private let call: TimingJSON

    // MARK: State

    private(set) var spans: [SentenceSpan] = []
    private(set) var timing: [TimingEntry] = []
    private(set) var source: TimingSource = .empty
    private(set) var narrationSourceText: String?
    /// Maps backend timing identifiers to the stable ids rendered by ReaderView.
    /// Backend segment ids are not guaranteed to use SentenceSpan's id scheme.
    private var readerIDsByTimingID: [String: String] = [:]

    // MARK: Init

    init(wpm: Int = 200, timing call: @escaping TimingJSON = SyncEngine.embeddedTiming) {
        self.wpm = wpm
        self.call = call
    }

    // MARK: Loading

    /// Load a chapter into the engine. `chapterDurationSeconds <= 0` means the
    /// duration is unknown: the table then follows the words-per-minute estimate.
    func load(chapter: EbookFulltext.Chapter, chapterDurationSeconds: Double, usesNarrationSource: Bool = false) {
        let response = Self.timing(
            chapterIndex: chapter.index, text: chapter.text,
            narrationHTML: usesNarrationSource ? chapter.html : nil,
            durationSeconds: chapterDurationSeconds, wpm: wpm,
            segments: chapter.segments ?? [], using: call)
        spans = response?.spans ?? []
        timing = response?.timing.map { TimingEntry(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) } ?? []
        readerIDsByTimingID = Dictionary(
            (response?.timing ?? []).map { ($0.id, $0.sentenceId) }, uniquingKeysWith: { first, _ in first })
        source = response.flatMap { TimingSource(rawValue: $0.source) } ?? .empty
        narrationSourceText = response?.sourceText
    }

    /// Resolve a timing id into the id used by ReaderView's sentence spans.
    /// Returns the original id when no translation is necessary.
    func readerSentenceID(forTimingID timingID: String?) -> String? {
        guard let timingID else { return nil }
        return readerIDsByTimingID[timingID] ?? timingID
    }

    // MARK: converter-core

    struct Response: Decodable {
        struct Entry: Decodable {
            let id: String
            let startMs: Int
            let endMs: Int
            let sentenceId: String
        }
        let source: String
        let spans: [SentenceSpan]
        let timing: [Entry]
        let sourceText: String?
        /// Where the requested `seekTextOffset` starts; absent when the audio does not cover it.
        let seekMs: Int?
    }

    /// converter-core's sentences and timing for one chapter; nil when the library cannot answer.
    static func timing(
        chapterIndex: Int, text: String, narrationHTML: String? = nil,
        durationSeconds: Double = 0, wpm: Int? = nil,
        segments: [EbookFulltext.Segment] = [], textOffset: Int? = nil, seekTextOffset: Int? = nil,
        using call: TimingJSON = embeddedTiming
    ) -> Response? {
        struct Request: Encodable {
            let chapterIndex: Int
            let text: String
            let narrationHtml: String?
            let durationSeconds: Double
            let wpm: Int?
            let segments: [EbookFulltext.Segment]
            let textOffset: Int?
            let seekTextOffset: Int?
        }
        let request = Request(
            chapterIndex: chapterIndex, text: text, narrationHtml: narrationHTML,
            durationSeconds: durationSeconds.isFinite ? max(0, durationSeconds) : 0,
            wpm: wpm.map { max(0, $0) }, segments: segments,
            textOffset: textOffset, seekTextOffset: seekTextOffset)
        guard let body = try? JSONEncoder().encode(request),
              let output = try? call(body) else { return nil }
        return try? JSONDecoder().decode(Response.self, from: output)
    }
}
