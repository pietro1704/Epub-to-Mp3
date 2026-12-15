import Foundation

/// Maps measured utterance ranges to publisher-rendered text without choosing
/// another occurrence of a repeated phrase. Whitespace may differ after HTML import.
enum ReaderSpokenTextResolver {
    /// Memoized work for one (chapter text, rendered text) pair. The narration follower and the highlight ask for
    /// the same passage several times a second; the regex compile and the whole-chapter scan run once per passage.
    private final class Memo: @unchecked Sendable {
        private let lock = NSRecursiveLock()
        private var chapterText = ""
        private var renderedText = ""
        private var matches: [MatchKey: NSTextCheckingResult?] = [:]
        private var wordRanges: [SpeechAudioAlignment.Passage: [Int: NSRange]] = [:]
        private var chunkTexts: [Range<Int>: String?] = [:]
        private(set) var matchComputations = 0
        private(set) var chunkComputations = 0
        private let limit = 24

        struct MatchKey: Hashable { let text: String; let sourceOffset: Int? }

        func withContext<T>(chapterText: String, renderedText: String, _ body: (Memo) -> T) -> T {
            lock.lock(); defer { lock.unlock() }
            if !isSameText(self.renderedText, renderedText) || self.chapterText != chapterText {
                self.chapterText = chapterText
                self.renderedText = renderedText
                matches.removeAll()
                wordRanges.removeAll()
                chunkTexts.removeAll()
            }
            return body(self)
        }

        func cachedChunkText(_ scalars: Range<Int>, compute: () -> String?) -> String? {
            if let hit = chunkTexts[scalars] { return hit }
            if chunkTexts.count >= limit { chunkTexts.removeAll() }
            chunkComputations += 1
            let text = compute()
            chunkTexts[scalars] = .some(text)
            return text
        }

        func cachedMatch(_ key: MatchKey, compute: () -> NSTextCheckingResult?) -> NSTextCheckingResult? {
            if let hit = matches[key] { return hit }
            if matches.count >= limit { matches.removeAll() }
            matchComputations += 1
            let value = compute()
            matches[key] = .some(value)
            return value
        }

        func cachedRanges(_ passage: SpeechAudioAlignment.Passage, compute: () -> [Int: NSRange]) -> [Int: NSRange] {
            if let hit = wordRanges[passage] { return hit }
            if wordRanges.count >= limit { wordRanges.removeAll() }
            let value = compute()
            wordRanges[passage] = value
            return value
        }

        func reset() {
            lock.lock(); defer { lock.unlock() }
            chapterText = ""; renderedText = ""
            matches.removeAll(); wordRanges.removeAll(); chunkTexts.removeAll(); matchComputations = 0; chunkComputations = 0
        }

        var computations: Int { lock.lock(); defer { lock.unlock() }; return matchComputations }
        var chunkWork: Int { lock.lock(); defer { lock.unlock() }; return chunkComputations }
    }
    private static let memo = Memo()

    /// How many full-chapter passage matches ran since `resetMemoForTesting()`. Test seam.
    static var matchComputationCount: Int { memo.computations }
    /// How many chunk texts were cut out of the chapter since `resetMemoForTesting()`. Test seam.
    static var chunkComputationCount: Int { memo.chunkWork }
    static func resetMemoForTesting() { memo.reset() }

    /// Whether two texts have the same UTF-16 units, which is what every cached range is measured in. `==`
    /// asks for canonical equivalence instead, and for a text view's bridged string that normalizes the whole
    /// chapter on every playback tick. `NSString.isEqual` walks such a string unit by unit too; copying the
    /// units in bulk and comparing the buffers is some 25 times faster.
    static func isSameText(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs as NSString, right = rhs as NSString
        guard left.length == right.length else { return false }
        func units(_ text: NSString) -> [unichar] {
            [unichar](unsafeUninitializedCapacity: text.length) { buffer, count in
                count = text.length
                if let start = buffer.baseAddress { text.getCharacters(start, range: NSRange(location: 0, length: count)) }
            }
        }
        // `memcmp`, not `==`: the arrays are long and a debug build compares them element by element.
        return units(left).withUnsafeBytes { a in
            units(right).withUnsafeBytes { b in
                guard let first = a.baseAddress, let second = b.baseAddress else { return true }
                return memcmp(first, second, a.count) == 0
            }
        }
    }

    static func word(_ spoken: SpeechAudioAlignment.Word, passage: SpeechAudioAlignment.Passage,
                     chapterText: String, renderedText: String) -> NSRange? {
        ranges(passage: passage, chapterText: chapterText, renderedText: renderedText)[spoken.location]
    }

    static func ranges(passage: SpeechAudioAlignment.Passage, chapterText: String,
                       renderedText: String) -> [Int: NSRange] {
        memo.withContext(chapterText: chapterText, renderedText: renderedText) { memo in
            memo.cachedRanges(passage) { computeRanges(passage: passage, chapterText: chapterText, renderedText: renderedText) }
        }
    }

    private static func computeRanges(passage: SpeechAudioAlignment.Passage, chapterText: String,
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
        chunkMatch(anchor, chapterText: chapterText, renderedText: renderedText)?.match.range
    }

    private static func chunkMatch(_ anchor: SpeechAudioAlignment.ChunkAnchor, chapterText: String,
                                   renderedText: String) -> (text: String, match: NSTextCheckingResult)? {
        guard anchor.sourceOffset >= 0, anchor.sourceLength > 0, anchor.sourceLength <= Int.max - anchor.sourceOffset
        else { return nil }
        // Finding the anchor walks the chapter from its start: once per chunk, not once per tick.
        let found = memo.withContext(chapterText: chapterText, renderedText: renderedText) { memo in
            memo.cachedChunkText(anchor.sourceOffset..<anchor.sourceOffset + anchor.sourceLength) {
                sourceRange(anchor, in: chapterText).map { String(chapterText.unicodeScalars[$0]) }
            }
        }
        guard let text = found else { return nil }
        return match(text, sourceOffset: anchor.sourceOffset,
                     chapterText: chapterText, renderedText: renderedText).map { (text, $0) }
    }

    /// The chapter text a chunk speaks; nil when the anchor does not fit this text.
    private static func sourceRange(_ anchor: SpeechAudioAlignment.ChunkAnchor,
                                    in chapterText: String) -> Range<String.Index>? {
        let scalars = chapterText.unicodeScalars
        guard anchor.sourceOffset >= 0, anchor.sourceLength > 0, anchor.sourceOffset < scalars.count,
              anchor.sourceLength <= scalars.count - anchor.sourceOffset else { return nil }
        let start = scalars.index(scalars.startIndex, offsetBy: anchor.sourceOffset)
        return start..<scalars.index(start, offsetBy: anchor.sourceLength)
    }

    /// A narrated chunk on the rendered page.
    struct ChunkTimeline {
        let range: NSRange
        /// Rendered sentence starts with known times, ascending in both.
        let points: [(location: Int, seconds: Double)]
        /// A narrated footnote has no text of its own at this point of the chapter: the end of the text
        /// spoken before it is held while the note is read.
        var holdsEnd = false

        /// Even speed between neighbouring known points; the chunk's ends are always known.
        func location(itemSeconds: Double, itemDuration: Double) -> Int? {
            guard range.length > 0 else { return nil }
            // Held whatever the time: a stream may not know its length yet.
            if holdsEnd { return NSMaxRange(range) - 1 }
            guard itemSeconds.isFinite, itemDuration.isFinite, itemDuration > 0 else { return nil }
            var from = (location: range.location, seconds: 0.0)
            var to = (location: NSMaxRange(range), seconds: itemDuration)
            for point in points where point.seconds < itemDuration {
                if point.seconds <= itemSeconds { from = point } else { to = point; break }
            }
            let span = NSRange(location: from.location, length: to.location - from.location)
            return ReaderSpokenTextResolver.location(in: span, itemSeconds: itemSeconds - from.seconds,
                                                     itemDuration: to.seconds - from.seconds)
        }
    }

    static func chunkTimeline(_ anchor: SpeechAudioAlignment.ChunkAnchor, chapterText: String,
                              renderedText: String) -> ChunkTimeline? {
        guard let found = chunkMatch(anchor, chapterText: chapterText, renderedText: renderedText) else { return nil }
        // The match has one capture per whitespace-separated token, spelled as in the source.
        var tokens: [(start: Int, length: Int, rendered: Int)] = []
        let scalars = found.text.unicodeScalars
        var index = scalars.startIndex
        var offset = 0
        for token in found.text.split(whereSeparator: { $0.isWhitespace }) {
            offset += scalars.distance(from: index, to: token.startIndex)
            let length = token.unicodeScalars.count
            tokens.append((offset, length, found.match.range(at: tokens.count + 1).location))
            offset += length
            index = token.endIndex
        }
        var points: [(location: Int, seconds: Double)] = []
        for mark in anchor.marks ?? [] {
            let relative = mark.sourceOffset - anchor.sourceOffset
            guard let token = tokens.last(where: { $0.start <= relative }),
                  relative < token.start + token.length else { continue }
            let first = scalars.index(scalars.startIndex, offsetBy: token.start)
            let marked = scalars.index(scalars.startIndex, offsetBy: relative)
            let location = token.rendered + String(scalars[first..<marked]).utf16.count
            guard mark.audioStart > (points.last?.seconds ?? 0),
                  location > (points.last?.location ?? found.match.range.location) else { continue }
            points.append((location, mark.audioStart))
        }
        let isNote = anchor.note != nil
        return ChunkTimeline(range: found.match.range, points: isNote ? [] : points, holdsEnd: isNote)
    }

    /// The chunk on the chapter text itself, in its UTF-16 offsets, for a page that shows the narrated
    /// text differently and so has no match for it.
    static func sourceTimeline(_ anchor: SpeechAudioAlignment.ChunkAnchor, chapterText: String) -> ChunkTimeline? {
        guard let source = sourceRange(anchor, in: chapterText) else { return nil }
        let scalars = chapterText.unicodeScalars
        let range = NSRange(source, in: chapterText)
        var points: [(location: Int, seconds: Double)] = []
        for mark in anchor.marks ?? [] where anchor.note == nil {
            let relative = mark.sourceOffset - anchor.sourceOffset
            guard relative > 0, anchor.sourceLength > relative, mark.audioStart > (points.last?.seconds ?? 0) else { continue }
            let location = scalars.index(source.lowerBound, offsetBy: relative).utf16Offset(in: chapterText)
            guard location > (points.last?.location ?? range.location) else { continue }
            points.append((location, mark.audioStart))
        }
        return ChunkTimeline(range: range, points: points, holdsEnd: anchor.note != nil)
    }

    /// The rendered passage narrated at `location` of a chunk: the sentence that contains it. `sentences` are
    /// the chapter's sentences in reading order, nil where the page shows one differently (a picture inside
    /// it). The narrated text between its neighbours then stands for such a sentence, so the highlight never
    /// stays on a sentence that was already read.
    static func narratedPassage(at location: Int, sentences: [NSRange?], chunk: NSRange,
                                rendered: NSString) -> NSRange? {
        let shown = sentences.enumerated().compactMap { index, range in range.map { (index: index, range: $0) } }
        if let sentence = shown.first(where: { NSLocationInRange(location, $0.range) }) { return sentence.range }
        let before = shown.last { NSMaxRange($0.range) <= location }
        let after = shown.first { $0.range.location > location }
        let lower = max(chunk.location, before.map { NSMaxRange($0.range) } ?? chunk.location)
        let upper = min(NSMaxRange(chunk), after?.range.location ?? NSMaxRange(chunk), rendered.length)
        if (before?.index ?? -1) + 1 < (after?.index ?? sentences.count), upper > lower {
            let between = rendered.substring(with: NSRange(location: lower, length: upper - lower))
            let text = between.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return NSRange(location: lower + (between as NSString).range(of: text).location,
                               length: (text as NSString).length)
            }
        }
        // Between two sentences: the one just read, or the first of the chunk when nothing was read yet.
        if let before, NSMaxRange(before.range) > chunk.location { return before.range }
        if let after, after.range.location < NSMaxRange(chunk) { return after.range }
        return nil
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
        memo.withContext(chapterText: chapterText, renderedText: renderedText) { memo in
            memo.cachedMatch(.init(text: text, sourceOffset: sourceOffset)) {
                computeMatch(text, sourceOffset: sourceOffset, chapterText: chapterText, renderedText: renderedText)
            }
        }
    }

    private static func computeMatch(_ text: String, sourceOffset: Int?, chapterText: String,
                                     renderedText: String) -> NSTextCheckingResult? {
        guard let expression = expression(for: text) else { return nil }
        var rendered = expression.matches(in: renderedText, range: NSRange(renderedText.startIndex..., in: renderedText))
        if rendered.isEmpty, let displayed = self.expression(for: text, separator: displayedSeparator) {
            rendered = displayed.matches(in: renderedText, range: NSRange(renderedText.startIndex..., in: renderedText))
        }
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

    /// Whitespace plus what the HTML import adds between narrated words: pictures and list markers.
    private static let displayedSeparator =
        "(?:\\s|\\x{FFFC}|[•◦▪‣⁃]|(?<=\\t)(?:\\d{1,3}|[A-Za-z]|[ivxlcIVXLC]{1,6})[.)](?=\\t))+"

    /// A footnote label: digits and the brackets or marks Rust accepts around them.
    private static func isNoteLabel(_ token: Substring) -> Bool {
        token.allSatisfy { $0.isNumber || "[](),*\u{2020}\u{2021}\u{A7}".contains($0) }
    }

    /// One capture per token. The chapter text puts a space before a footnote label that the
    /// rendered page glues to the previous word, so spacing next to a label is optional.
    static func expression(for text: String, separator: String = "\\s+") -> NSRegularExpression? {
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return nil }
        var pattern = ""
        for (index, token) in tokens.enumerated() {
            if index > 0 { pattern += isNoteLabel(token) || isNoteLabel(tokens[index - 1]) ? "\\s*" : separator }
            pattern += "(" + NSRegularExpression.escapedPattern(for: String(token)) + ")"
        }
        return try? NSRegularExpression(pattern: pattern)
    }

    /// The first rendered range of `text` at or after `cursor`, tolerant of label spacing.
    static func firstRange(of text: String, in rendered: NSString, from cursor: Int) -> NSRange {
        let window = NSRange(location: cursor, length: rendered.length - cursor)
        let literal = rendered.range(of: text, range: window)
        if literal.location != NSNotFound { return literal }
        return expression(for: text)?.firstMatch(in: rendered as String, range: window)?.range
            ?? NSRange(location: NSNotFound, length: 0)
    }
}
