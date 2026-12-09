import Foundation

/// Whether an internal link leads to a footnote/endnote rather than a plain cross-reference.
/// The Rust parser decides (`Chapter.noteLinks`); the client only reads the flag.
enum ReaderNoteTarget {
    static func isNote(url: URL, in chapter: EbookFulltext.Chapter) -> Bool {
        guard let href = ReaderLinkResolver.href(for: url) else { return false }
        return chapter.noteLinks?.contains(href) ?? false
    }
}
