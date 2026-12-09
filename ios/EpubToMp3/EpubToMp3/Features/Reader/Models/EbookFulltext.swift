import Foundation

/// The book payload the reader renders: one entry per chapter with its reader text,
/// optional HTML/CSS, speech text and resources. The runtime prepares it; the app
/// decodes and caches it. A chapter is identified by `index`, its title is `name`,
/// and `id` is `String(index)` for native list identity.
///
/// ```json
/// {
///   "bookTitle": "Foundation",
///   "bookAuthor": "Asimov",
///   "chapters": [
///     {"index": 1, "name": "Prologue", "text": "...",
///      "html": "<p>...</p>", "css": "...", "charCount": 1234}
///   ]
/// }
/// ```
///
/// `segments` is optional and absent from current payloads; `SyncEngine` then
/// falls back to WPM estimation.
struct EbookFulltext: Codable, Equatable, Sendable {

    /// One sentence-level segment with millisecond timestamps relative to
    /// the start of the chapter audio. Optional in the response; the
    /// current backend does not emit this field, but `SyncEngine` will
    /// prefer it over WPM estimation when present.
    struct Segment: Codable, Equatable, Hashable, Sendable {
        let id: String?
        let text: String
        let startMs: Int?
        let endMs: Int?
    }

    /// One footnote body extracted for a chapter — the same `{number,
    /// text}` pairs the speech pipeline already narrates inline. Used to
    /// power a native "Footnotes" sheet instead of trying to resolve a
    /// clickable in-document anchor (fragile: the reference can point at a
    /// separate notes file the sanitizer doesn't preserve cross-document).
    struct Footnote: Codable, Equatable, Hashable, Sendable {
        let number: String?
        let text: String
    }

    struct Chapter: Codable, Equatable, Identifiable, Sendable {
        struct Resource: Codable, Equatable, Hashable, Sendable {
            let href: String
            let mediaType: String?
            /// Inline bytes. Only small resources and payloads written before M-02 carry them.
            let dataBase64: String?
            /// Content-addressed file, relative to the reader cache directory, holding the bytes
            /// of a large resource. Absent from payloads written before M-02.
            var file: String? = nil
        }

        let index: Int
        var name: String?
        /// Zip-root-relative EPUB document path, retained so a reader can
        /// resolve a relative `<a href>` to the chapter that owns it.
        let sourcePath: String?
        let text: String
        /// Canonical parser-prepared payload for TTS. This is deliberately
        /// separate from reader-facing `text`, because it includes structural
        /// speech cues and may retain formatting markers until the conversion
        /// pipeline resolves them. Absent from older backend payloads.
        let speechText: String?
        let html: String?
        let css: String?
        let charCount: Int?
        let segments: [Segment]?
        var resources: [Resource]?
        let footnotes: [Footnote]?
        /// Hrefs of this chapter's links that lead to a footnote/endnote (decided by the Rust parser).
        let noteLinks: [String]?
        /// The reader's own name for this chapter. Left out of the coding keys, so it is
        /// never written into prepared book text.
        var customName: String? = nil

        private enum CodingKeys: String, CodingKey {
            case index, name, sourcePath, text, speechText, html, css, charCount, segments
            case resources, footnotes, noteLinks
        }

        /// A cached chapter is usable only when it contains something the
        /// native reader can render. This rejects stale
        /// parser caches that contain titles but no body payload.
        var hasReadableContent: Bool {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(html?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }

        init(
            index: Int,
            name: String?,
            sourcePath: String? = nil,
            text: String,
            speechText: String? = nil,
            html: String?,
            css: String?,
            charCount: Int?,
            segments: [Segment]?,
            resources: [Resource]? = nil,
            footnotes: [Footnote]? = nil,
            noteLinks: [String]? = nil
        ) {
            self.index = index
            self.name = name
            self.sourcePath = sourcePath
            self.text = text
            self.speechText = speechText
            self.html = html
            self.css = css
            self.charCount = charCount
            self.segments = segments
            self.resources = resources
            self.footnotes = footnotes
            self.noteLinks = noteLinks
        }

        var id: String { String(index) }

        /// Convert the backend's 1-based chapter index into the
        /// 0-based EPUB axis that `InstantReaderIndexMapper`,
        /// `WidgetDataSync`, and
        /// `cacheManager` all expect. Pre-slice-21 the search
        /// overlay handoff in the native reader skipped this
        /// conversion, so jumping to a search result wrote a
        /// 1-based value into a 0-based field and the player /
        /// widget / saved cursor all drifted by one chapter.
        var zeroBasedEpubIndex: Int { max(0, index - 1) }

        var displayTitle: String {
            if let customName { return customName }
            if let heading = Self.firstHTMLHeading(in: html) {
                if let name, !name.isEmpty, !Self.isGeneratedChapterLabel(name) {
                    return name
                }
                return heading
            }
            if let name, Self.isGeneratedChapterLabel(name),
               let textHeading = Self.firstTextHeading(in: text) {
                return textHeading
            }
            if let name, !name.isEmpty { return name }
            return L10n.string("player.chapter", index)
        }

        var hasGeneratedName: Bool {
            guard let name, !name.isEmpty else { return true }
            return Self.isGeneratedChapterLabel(name)
        }

        var tocTitle: String? {
            if let customName { return customName }
            let title = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return hasGeneratedName && Self.isGeneratedChapterLabel(title) ? nil : title
        }

        private static func isGeneratedChapterLabel(_ value: String) -> Bool {
            value.range(
                of: #"(?i)^\s*(chapter|cap[ií]tulo|chapitre|kapitel|capitolo)\s*\d+[\s.:\-]*$"#,
                options: .regularExpression
            ) != nil
        }

        private static func firstTextHeading(in text: String) -> String? {
            for line in text.components(separatedBy: .newlines) {
                let candidate = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !candidate.isEmpty, candidate.count <= 160 else { continue }
                if candidate.range(of: #"(?i)^(chapter|cap[ií]tulo)\s+\d+[\s.:\-]*$"#, options: .regularExpression) == nil {
                    return candidate
                }
            }
            return nil
        }

        private static func firstHTMLHeading(in html: String?) -> String? {
            guard let html else { return nil }
            guard let match = html.range(
                of: #"(?is)<h[1-6][^>]*>.*?</h[1-6]>"#,
                options: .regularExpression
            ) else { return nil }
            let raw = String(html[match])
            let withoutTags = raw.replacingOccurrences(of: #"(?is)<[^>]+>"#, with: "", options: .regularExpression)
            let decoded = withoutTags
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return decoded.isEmpty ? nil : decoded
        }

        /// Naive sentence splitter — breaks on `.`, `?`, `!` followed by
        /// whitespace. Good enough for highlight granularity; not
        /// publication-quality. Used when `segments` is absent.
        ///
        /// Returns `(id, text, startCharOffset, endCharOffset)` tuples.
        func splitSentences() -> [SentenceSpan] {
            let normalized = Self.stripLeadingArtifact(Self.collapseHardWraps(text))
            var spans: [SentenceSpan] = []
            let chars = Array(normalized)
            var start = 0
            var i = 0
            var sentenceIdx = 0

            while i < chars.count {
                let c = chars[i]
                let isTerminator = (c == "." || c == "?" || c == "!")
                let nextIsBoundary: Bool = {
                    guard i + 1 < chars.count else { return true }
                    let n = chars[i + 1]
                    return n == " " || n == "\t" || n == "\n" || n == "\r"
                }()

                if isTerminator && nextIsBoundary {
                    let endExclusive = i + 1
                    let raw = String(chars[start..<endExclusive])
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        spans.append(SentenceSpan(
                            id: "\(index):\(sentenceIdx)",
                            text: trimmed,
                            startChar: start,
                            endChar: endExclusive
                        ))
                        sentenceIdx += 1
                    }
                    var j = endExclusive
                    while j < chars.count && (chars[j] == " " || chars[j] == "\t" || chars[j] == "\n" || chars[j] == "\r") {
                        j += 1
                    }
                    start = j
                    i = j
                    continue
                }
                i += 1
            }
            if start < chars.count {
                let raw = String(chars[start..<chars.count])
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    spans.append(SentenceSpan(
                        id: "\(index):\(sentenceIdx)",
                        text: trimmed,
                        startChar: start,
                        endChar: chars.count
                    ))
                }
            }
            return spans
        }

        /// Strip EPUB artifact codes from the start of chapter text.
        /// These are file-level identifiers like "c34", "c4H7", "c60"
        /// that some EPUB converters embed as visible text.
        static func stripLeadingArtifact(_ text: String) -> String {
            let pattern = #"^[a-z][A-Z0-9][A-Za-z0-9]*\s*(\n|$)"#
            guard let range = text.range(of: pattern, options: .regularExpression) else {
                return text
            }
            var result = String(text[range.upperBound...])
            while result.hasPrefix("\n") { result.removeFirst() }
            return result
        }

        /// Join hard line-wraps (single `\n` mid-paragraph) into spaces.
        /// Preserves paragraph breaks (`\n\n`). Handles PDF-style column
        /// wrapping where words are split across lines ("f\ncado" → "ficado").
        static func collapseHardWraps(_ text: String) -> String {
            text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\n\n", with: "\u{FFFE}")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\u{FFFE}", with: "\n\n")
        }
    }

    /// One TOC entry, hierarchy pre-resolved server-side (`chapterIndex`
    /// already points at the compacted `chapters[].index`, or `nil` when
    /// the href targets a dropped/empty chapter). The client never matches
    /// a raw href against a chapter path.
    struct TocEntry: Codable, Equatable, Sendable {
        let title: String
        let level: Int
        let chapterIndex: Int?
        let children: [TocEntry]
        /// Set when the entry opens a heading inside its chapter instead of the chapter start.
        var heading: HeadingAnchor? = nil
    }

    /// A heading inside a chapter, found again in whatever text a reader renders.
    struct HeadingAnchor: Codable, Equatable, Sendable {
        let title: String
        /// Where Rust found the heading, as a fraction of the chapter's text.
        let position: Double

        /// UTF-16 offset of the line that holds the heading. Titles repeat and may appear in a
        /// printed contents list, so the line closest to `position` wins.
        func location(in text: String) -> Int {
            func normalized(_ line: String) -> String {
                line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            let string = text as NSString
            let expected = Int(position * Double(string.length))
            let wanted = normalized(title)
            var best: Int?
            string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                       options: .byLines) { line, range, _, _ in
                guard let line, normalized(line) == wanted else { return }
                if best.map({ abs(range.location - expected) < abs($0 - expected) }) ?? true {
                    best = range.location
                }
            }
            return best ?? min(max(expected, 0), max(string.length - 1, 0))
        }
    }

    let jobId: String
    let bookTitle: String?
    let bookAuthor: String?
    let chapters: [Chapter]
    let toc: [TocEntry]?
    /// True once the parser asked Rust for heading contents; `nil` in payloads prepared before that.
    var headingContentsChecked: Bool? = nil
    /// True once the parser knew about chapter files the navigation skips.
    var splitContentsChecked: Bool? = nil
    /// Set once rows without a Rust chapter were placed through the book's navigation.
    var unplacedRowsChecked: Bool? = nil
    /// Set once contents rows that point inside a chapter file were placed on the reader text.
    var fragmentContentsChecked: Bool? = nil

    init(
        jobId: String,
        bookTitle: String?,
        bookAuthor: String?,
        chapters: [Chapter],
        toc: [TocEntry]? = nil
    ) {
        self.jobId = jobId
        self.bookTitle = bookTitle
        self.bookAuthor = bookAuthor
        self.chapters = chapters
        self.toc = toc
    }

    /// The book with the reader's chapter names; chapters without one keep their automatic name.
    /// The same book with every chapter's resources replaced by `transform`.
    func mappingResources(_ transform: ([Chapter.Resource]) -> [Chapter.Resource]) -> EbookFulltext {
        let mapped = chapters.map { chapter in
            var chapter = chapter
            chapter.resources = chapter.resources.map(transform)
            return chapter
        }
        var copy = EbookFulltext(jobId: jobId, bookTitle: bookTitle, bookAuthor: bookAuthor,
                                 chapters: mapped, toc: toc)
        copy.headingContentsChecked = headingContentsChecked
        copy.splitContentsChecked = splitContentsChecked
        copy.unplacedRowsChecked = unplacedRowsChecked
        return copy
    }

    func applyingChapterNames(_ names: [Int: String]) -> EbookFulltext {
        guard !names.isEmpty || chapters.contains(where: { $0.customName != nil }) else { return self }
        let renamed = chapters.map { chapter in
            var chapter = chapter
            chapter.customName = names[chapter.index]
            return chapter
        }
        var copy = EbookFulltext(jobId: jobId, bookTitle: bookTitle, bookAuthor: bookAuthor,
                                 chapters: renamed, toc: toc)
        copy.headingContentsChecked = headingContentsChecked
        copy.splitContentsChecked = splitContentsChecked
        copy.unplacedRowsChecked = unplacedRowsChecked
        copy.fragmentContentsChecked = fragmentContentsChecked
        return copy
    }
}

/// Sentence span produced either by `Chapter.splitSentences()` or by
/// projecting `EbookFulltext.Segment` onto character offsets. Used by
/// `SyncEngine` to build its lookup table and by `ReaderView` to render
/// individual `Text` rows with stable identity.
struct SentenceSpan: Equatable, Hashable, Identifiable {
    let id: String
    let text: String
    let startChar: Int
    let endChar: Int
}
