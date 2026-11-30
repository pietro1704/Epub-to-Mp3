import Foundation

/// Maps measured utterance ranges to publisher-rendered text without choosing
/// another occurrence of a repeated phrase. Whitespace may differ after HTML import.
enum ReaderSpokenTextResolver {
    static func word(_ spoken: SpeechAudioAlignment.Word, passage: SpeechAudioAlignment.Passage,
                     chapterText: String, renderedText: String) -> NSRange? {
        ranges(passage: passage, chapterText: chapterText, renderedText: renderedText)[spoken.location]
    }

    static func ranges(passage: SpeechAudioAlignment.Passage, chapterText: String,
                       renderedText: String) -> [Int: NSRange] {
        guard let match = match(passage.text, sourceOffset: passage.sourceOffset,
                                chapterText: chapterText, renderedText: renderedText) else { return [:] }
        // Each non-whitespace run has a capture, so changes in HTML whitespace
        // cannot shift later words. A marker must fit inside one captured run.
        let source = passage.text as NSString
        let tokens = (try? NSRegularExpression(pattern: "\\S+").matches(in: passage.text,
            range: NSRange(location: 0, length: source.length))) ?? []
        var ranges: [Int: NSRange] = [:]
        for spoken in passage.words {
            guard let token = tokens.firstIndex(where: { NSIntersectionRange($0.range, spoken.range) == spoken.range }),
                  token + 1 < match.numberOfRanges else { continue }
            let range = match.range(at: token + 1)
            let delta = spoken.location - tokens[token].range.location
            let result = NSRange(location: range.location + delta, length: spoken.length)
            guard NSMaxRange(result) <= NSMaxRange(range),
                  (renderedText as NSString).substring(with: result) == source.substring(with: spoken.range) else { continue }
            ranges[spoken.location] = result
        }
        return ranges
    }

    /// The rendered range of the text a streamed chunk speaks.
    static func chunkRange(_ anchor: SpeechAudioAlignment.ChunkAnchor, chapterText: String,
                           renderedText: String) -> NSRange? {
        let scalars = chapterText.unicodeScalars
        guard anchor.sourceOffset >= 0, anchor.sourceLength > 0, anchor.sourceOffset < scalars.count,
              anchor.sourceLength <= scalars.count - anchor.sourceOffset else { return nil }
        let start = scalars.index(scalars.startIndex, offsetBy: anchor.sourceOffset)
        let end = scalars.index(start, offsetBy: anchor.sourceLength)
        return match(String(scalars[start..<end]), sourceOffset: anchor.sourceOffset,
                     chapterText: chapterText, renderedText: renderedText)?.range
    }

    /// A streamed chunk on the rendered page.
    struct ChunkTimeline {
        let range: NSRange

        func location(itemSeconds: Double, itemDuration: Double) -> Int? {
            ReaderSpokenTextResolver.location(in: range, itemSeconds: itemSeconds, itemDuration: itemDuration)
        }
    }

    static func chunkTimeline(_ anchor: SpeechAudioAlignment.ChunkAnchor, chapterText: String,
                              renderedText: String) -> ChunkTimeline? {
        chunkRange(anchor, chapterText: chapterText, renderedText: renderedText).map { ChunkTimeline(range: $0) }
    }

    /// An estimate inside a chunk at the speed of its own audio; never a measured word.
    static func location(in range: NSRange, itemSeconds: Double, itemDuration: Double) -> Int? {
        guard range.length > 0, itemSeconds.isFinite, itemDuration.isFinite, itemDuration > 0 else { return nil }
        let fraction = min(1, max(0, itemSeconds / itemDuration))
        return range.location + min(range.length - 1, Int(fraction * Double(range.length)))
    }

    /// The occurrence of `text` that starts at `sourceOffset`, when it is not unique.
    private static func match(_ text: String, sourceOffset: Int?, chapterText: String,
                              renderedText: String) -> NSTextCheckingResult? {
        guard let expression = expression(for: text) else { return nil }
        let rendered = expression.matches(in: renderedText, range: NSRange(renderedText.startIndex..., in: renderedText))
        if rendered.count == 1 { return rendered.first }
        guard let source = sourceOffset else { return nil }
        let scalars = chapterText.unicodeScalars
        guard source >= 0, source <= scalars.count else { return nil }
        let index = scalars.index(scalars.startIndex, offsetBy: source)
        let offset = index.utf16Offset(in: chapterText)
        let canonical = expression.matches(in: chapterText, range: NSRange(chapterText.startIndex..., in: chapterText))
        guard let occurrence = canonical.firstIndex(where: { $0.range.location == offset }),
              canonical.count == rendered.count else { return nil }
        return rendered[occurrence]
    }

    private static func expression(for text: String) -> NSRegularExpression? {
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return nil }
        let pattern = tokens.map { "(" + NSRegularExpression.escapedPattern(for: String($0)) + ")" }.joined(separator: "\\s+")
        return try? NSRegularExpression(pattern: pattern)
    }
}
