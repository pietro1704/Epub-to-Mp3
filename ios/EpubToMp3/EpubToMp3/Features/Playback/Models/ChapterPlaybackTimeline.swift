import Foundation

/// Chapter media time is independent of the amount of audio buffered locally.
struct ChapterPlaybackTimeline: Equatable {
    let duration: TimeInterval
    let isEstimated: Bool

    init(estimate: TimeInterval?, confirmed: TimeInterval?) {
        if let confirmed, confirmed.isFinite, confirmed > 0 {
            duration = confirmed
            isEstimated = false
        } else {
            duration = estimate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
            isEstimated = duration > 0
        }
    }

    /// The JSON call into converter-core (`converter_chapter_duration_estimates_json_v1`).
    typealias EstimateJSON = (Data) throws -> Data

    /// The embedded converter-ffi, loaded once. Swift keeps no copy of the duration formula:
    /// when the converter library cannot answer, the estimate is 0.
    static let embeddedEstimate: EstimateJSON = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.chapterDurationEstimatesJSON(request: $0) }
    }()

    static func estimate(for chapter: EbookFulltext.Chapter, using call: EstimateJSON = embeddedEstimate) -> TimeInterval {
        estimate(text: chapter.speechText ?? chapter.text, using: call)
    }

    static func estimate(text: String, using call: EstimateJSON = embeddedEstimate) -> TimeInterval {
        estimates(for: [(index: 0, text: text)], using: call)[0] ?? 0
    }

    static func estimates(for chapters: [EbookFulltext.Chapter], using call: EstimateJSON = embeddedEstimate) -> [Int: TimeInterval] {
        estimates(
            for: chapters.map { (index: $0.zeroBasedEpubIndex, text: $0.speechText ?? $0.text) },
            using: call
        )
    }

    /// Words of `text` from Unicode scalar `offset` on: runs of scalars without the Unicode
    /// `White_Space` property, as `converter_core::chapter_duration::word_count` counts them
    /// (pinned by the shared `chapterWordCount` contract case).
    static func wordCount(_ text: String, fromScalarOffset offset: Int = 0) -> Int {
        var words = 0
        var inWord = false
        var skipped = 0
        for scalar in text.unicodeScalars {
            if skipped < offset {
                skipped += 1
                continue
            }
            let value = scalar.value
            let isWhitespace = value < 0x80 ? value == 0x20 || (0x09...0x0D).contains(value)
                : scalar.properties.isWhitespace
            if isWhitespace {
                inWord = false
            } else if !inWord {
                inWord = true
                words += 1
            }
        }
        return words
    }

    /// One converter-core call for every entry. Only word counts cross the boundary: the
    /// request stays a few bytes per chapter however long the book is.
    static func estimates(
        for entries: [(index: Int, text: String)],
        using call: EstimateJSON = embeddedEstimate
    ) -> [Int: TimeInterval] {
        guard !entries.isEmpty else { return [:] }
        struct Entry: Encodable {
            let index: Int
            let words: Int
        }
        struct Request: Encodable { let chapters: [Entry] }
        struct Response: Decodable { let byIndex: [String: Double] }
        let request = Request(chapters: entries.map { Entry(index: $0.index, words: wordCount($0.text)) })
        guard let payload = try? JSONEncoder().encode(request),
              let reply = try? call(payload),
              let decoded = try? JSONDecoder().decode(Response.self, from: reply) else {
            return [:]
        }
        return decoded.byIndex.reduce(into: [:]) { result, pair in
            if let index = Int(pair.key), pair.value.isFinite, pair.value >= 0 {
                result[index] = pair.value
            }
        }
    }

    enum RelativePosition: Equatable {
        case target(chapter: Int, time: TimeInterval)
        case needsDuration(chapter: Int)
    }

    /// Walk only the chapters crossed by the offset. A duration estimate is
    /// never proof that a forward skip can leave an unfinished stream.
    static func resolveRelativePosition(
        chapter: Int, time: TimeInterval, chapters: [Int],
        waitForForwardDuration: Bool = true, duration: (Int) -> TimeInterval?
    ) -> RelativePosition? {
        guard time.isFinite, var index = chapters.firstIndex(of: chapter) else { return nil }
        var position = time
        func measured(_ chapter: Int) -> TimeInterval? {
            guard let value = duration(chapter), value.isFinite, value > 0 else { return nil }
            return value
        }

        while position < 0 {
            guard index > chapters.startIndex else { return .target(chapter: chapters[index], time: 0) }
            index -= 1
            let previous = chapters[index]
            guard let length = measured(previous) else { return .needsDuration(chapter: previous) }
            position += length
        }
        while true {
            let current = chapters[index]
            guard let length = measured(current) else {
                return waitForForwardDuration ? .needsDuration(chapter: current) : .target(chapter: current, time: position)
            }
            if position < length { return .target(chapter: current, time: position) }
            guard index < chapters.count - 1 else { return .target(chapter: current, time: length) }
            position -= length
            index += 1
        }
    }

    func remaining(position: TimeInterval, rate: Double) -> TimeInterval {
        guard position.isFinite, rate.isFinite, rate > 0 else { return 0 }
        return max(0, duration - max(0, position)) / rate
    }
}
