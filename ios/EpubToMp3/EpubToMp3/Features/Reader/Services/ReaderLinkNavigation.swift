import Foundation

/// What following a reader link does on Mac, iPhone and iPad. Each platform only draws the
/// preview or notice and reveals the anchor in its own viewport.
@MainActor
enum ReaderLinkNavigation {
    struct Preview {
        let target: ReaderLinkResolver.InternalTarget
        let chapter: EbookFulltext.Chapter
        /// The destination in the reader's chapter order.
        let position: Int
        let offersJump: Bool
    }

    enum Outcome {
        /// The system opens it.
        case external
        case preview(Preview)
        case footnote(EbookFulltext.Footnote)
        case unavailable
    }

    static func resolve(_ url: URL, linkText: String, document: ReaderDocument) -> Outcome {
        if ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") { return .external }
        let origin = document.selectedChapter
        let chapters: [EbookFulltext.Chapter]
        let positions: [Int]
        // Before the whole book is read, the reader holds only the prepared chapter.
        if let fulltext = document.fulltext {
            chapters = fulltext.chapters
            positions = Array(chapters.indices)
        } else if let prepared = document.activePreparedChapter, prepared.chapterOrdinal == origin {
            chapters = [prepared.chapter]
            positions = [origin]
        } else { return .unavailable }
        guard let currentPosition = positions.firstIndex(of: origin) else { return .unavailable }
        let current = chapters[currentPosition]
        // Only an exact target navigates; a title guess does not.
        if let target = ReaderLinkResolver.internalTarget(for: url, currentChapter: current, chapters: chapters) {
            let position = positions[target.chapterPosition]
            // A same-chapter note needs no jump; a note elsewhere or a plain cross-reference keeps it.
            let offersJump = ReaderNoteSheetSizing.showsJump(originChapter: origin, targetChapter: position,
                targetIsNote: ReaderNoteTarget.isNote(url: url, in: current))
            return .preview(Preview(target: target, chapter: chapters[target.chapterPosition],
                                    position: position, offersJump: offersJump))
        }
        if case .footnote(let note) = ReaderLinkResolver.destination(for: url, linkText: linkText,
            currentChapter: current, chapters: chapters) {
            return .footnote(note)
        }
        return .unavailable
    }

    /// Opens the destination. When `reveal` cannot find the anchor, the reader returns to where
    /// it was and the result is false.
    static func follow(to position: Int, document: ReaderDocument, show: (Int) -> Void, layout: () -> Void,
                       captureViewport: () -> () -> Void, reveal: () -> Bool) -> Bool {
        let origin = document.selectedChapter
        let restoreViewport = captureViewport()
        document.selectedChapter = position
        show(position)
        layout()
        if reveal() { return true }
        document.selectedChapter = origin
        show(origin)
        layout()
        restoreViewport()
        return false
    }
}
