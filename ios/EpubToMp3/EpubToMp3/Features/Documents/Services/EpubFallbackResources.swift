import Foundation

enum EpubFallbackResources {
    static func images(
        in html: String,
        chapterPath: String,
        archiveURL: URL
    ) -> [EbookFulltext.Chapter.Resource] {
        let pattern = try? NSRegularExpression(
            pattern: #"(?i)<img\b[^>]*\bsrc\s*=\s*([\"'])([^\"']+)\1[^>]*>"#
        )
        let range = NSRange(html.startIndex..., in: html)
        let chapterDirectory = (chapterPath as NSString).deletingLastPathComponent
        return (pattern?.matches(in: html, range: range) ?? []).compactMap { match in
            guard let hrefRange = Range(match.range(at: 2), in: html) else { return nil }
            let href = String(html[hrefRange])
            guard !href.lowercased().hasPrefix("data:") else { return nil }
            let path = memberPath(href, chapterDirectory: chapterDirectory)
            guard let data = ZipReader.extract(member: path, from: archiveURL),
                  !data.isEmpty, data.count <= 12 * 1024 * 1024 else { return nil }
            let mediaType = mimeType(for: path)
            return EbookFulltext.Chapter.Resource(
                href: href,
                mediaType: mediaType,
                dataBase64: data.base64EncodedString()
            )
        }
    }

    /// The HTML importer ignores SVG, so a picture wrapped in SVG becomes a plain image.
    static func inliningSvgPictures(_ html: String) -> String {
        guard html.range(of: "<svg", options: .caseInsensitive) != nil,
              let svg = try? NSRegularExpression(pattern: #"(?is)<svg\b.*?</svg>"#),
              let picture = try? NSRegularExpression(
                  pattern: #"(?i)<image\b[^>]*?\s(?:xlink:)?href\s*=\s*["']([^"']+)["']"#)
        else { return html }
        var result = html
        for match in svg.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let block = String(result[range])
            let sources = picture.matches(in: block, range: NSRange(block.startIndex..., in: block)).compactMap {
                Range($0.range(at: 1), in: block).map { String(block[$0]) }
            }
            // A drawing without pictures stays as written.
            guard !sources.isEmpty else { continue }
            result.replaceSubrange(range, with: sources.map { "<img src=\"\($0)\"/>" }.joined())
        }
        return result
    }

    /// Hrefs of the stylesheets a chapter links, in cascade order.
    static func linkedStylesheetHrefs(in html: String) -> [String] {
        guard let links = try? NSRegularExpression(pattern: #"(?i)<link\b[^>]*>"#),
              let href = try? NSRegularExpression(pattern: #"(?i)\bhref\s*=\s*([\"'])([^\"']+)\1"#) else { return [] }
        return links.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let range = Range(match.range, in: html) else { return nil }
            let tag = String(html[range])
            guard tag.range(of: #"(?i)\brel\s*=\s*[\"']stylesheet[\"']|text/css"#, options: .regularExpression) != nil,
                  let found = href.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
                  let value = Range(found.range(at: 2), in: tag) else { return nil }
            return String(tag[value])
        }
    }

    /// The publisher CSS of a chapter: nil when it links none, empty when none can be read.
    static func stylesheets(in html: String, chapterPath: String, archiveURL: URL,
                            loaded: inout [String: String]) -> String? {
        let hrefs = linkedStylesheetHrefs(in: html)
        guard !hrefs.isEmpty else { return nil }
        let chapterDirectory = (chapterPath as NSString).deletingLastPathComponent
        return hrefs.map { href in
            let path = memberPath(href, chapterDirectory: chapterDirectory)
            if let css = loaded[path] { return css }
            // Every chapter carries its own copy, so one oversized sheet is not imported.
            let data = ZipReader.extract(member: path, from: archiveURL).flatMap { $0.count <= 512 * 1024 ? $0 : nil }
            let css = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) } ?? ""
            loaded[path] = css
            return css
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Extracts only explicitly-linked footnote bodies, with strict per-file
    /// bounds. This keeps a fallback payload navigable without duplicating
    /// the canonical parser's general TOC and note extraction logic.
    static func footnotes(
        in html: String,
        chapterPath: String,
        archiveURL: URL
    ) -> [EbookFulltext.Footnote] {
        let anchorPattern = try? NSRegularExpression(
            pattern: #"(?is)<a\b[^>]*\bhref\s*=\s*([\"'])([^\"']+)\1[^>]*>(.*?)</a\s*>"#
        )
        let range = NSRange(html.startIndex..., in: html)
        let chapterDirectory = (chapterPath as NSString).deletingLastPathComponent
        var notes: [EbookFulltext.Footnote] = []
        var seen = Set<String>()
        for match in anchorPattern?.matches(in: html, range: range) ?? [] {
            guard let hrefRange = Range(match.range(at: 2), in: html),
                  let labelRange = Range(match.range(at: 3), in: html) else { continue }
            let href = String(html[hrefRange])
            let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let targetPath = String(parts[0])
            let fragment = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            let marker = "\(targetPath)#\(fragment)".lowercased()
            guard marker.contains("foot") || marker.contains("note") else { continue }
            let path: String
            if targetPath.isEmpty {
                path = chapterPath
            } else {
                path = memberPath(targetPath, chapterDirectory: chapterDirectory)
            }
            guard let data = ZipReader.extract(member: path, from: archiveURL),
                  !data.isEmpty, data.count <= 2 * 1024 * 1024,
                  let targetHTML = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1),
                  let body = elementBody(withID: fragment, in: targetHTML) else { continue }
            var text = EpubFallbackText.stripHTML(body).trimmingCharacters(in: .whitespacesAndNewlines)
            if isNoteLabel(text),
               let rest = paragraphRemainder(afterLabelLinkWithID: fragment, label: text, in: targetHTML) {
                text = rest
            }
            // A body that is only a number is a back link, not a note.
            guard !text.isEmpty, !isNoteLabel(text) else { continue }
            let number = EpubFallbackText.stripHTML(String(html[labelRange]))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(number)|\(text)"
            guard seen.insert(key).inserted else { continue }
            notes.append(.init(number: number.isEmpty ? nil : number, text: text))
        }
        return notes
    }

    /// The ZIP member a chapter's relative URL names: no query or fragment, percent-decoded.
    private static func memberPath(_ href: String, chapterDirectory: String) -> String {
        let clean = String(href.prefix { $0 != "#" && $0 != "?" })
        let decoded = clean.removingPercentEncoding ?? clean
        return EpubArchivePath.normalize(chapterDirectory.isEmpty ? decoded : "\(chapterDirectory)/\(decoded)")
    }

    /// "1", "[3]", "*": a footnote marker rather than note text.
    private static func isNoteLabel(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 6
            && trimmed.allSatisfy { $0.isNumber || "[]()*†‡§.".contains($0) }
    }

    /// `<p><a id="fn1" href="#ref1">1</a> Body</p>`: the id names the number link that opens
    /// its paragraph, so the note is the paragraph text after the number.
    private static func paragraphRemainder(afterLabelLinkWithID identifier: String, label: String,
                                           in html: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: identifier)
        let pattern = #"(?is)<(p|div|li|aside|dd|td|blockquote|section)\b[^>]*>\s*<a\b[^>]*(?:xml:)?id\s*=\s*([\"'])"#
            + escaped
            + #"\2[^>]*>.*?</a\s*>(.*?)</\1\s*>"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 3), in: html) else { return nil }
        return EpubFallbackText.stripHTML(String(html[range])).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func elementBody(withID identifier: String, in html: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: identifier)
        let pattern = #"(?is)<([a-z][\w:-]*)\b[^>]*(?:xml:)?id\s*=\s*([\"'])"#
            + escaped
            + #"\2[^>]*>(.*?)</\1\s*>"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                in: html,
                range: NSRange(html.startIndex..., in: html)
              ),
              let range = Range(match.range(at: 3), in: html) else { return nil }
        return String(html[range])
    }

    private static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "webp": return "image/webp"
        default: return "image/png"
        }
    }

}
