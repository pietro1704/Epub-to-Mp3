import Foundation

/// One row in a reader's chapter list — shared by `BookOpenScreenController`
/// (iOS) and `MacReaderViewController` (macOS) so the TOC-hierarchy display
/// logic exists in exactly one place.
struct ReaderTocRow: Equatable {
    let title: String
    let level: Int
    /// 0-based index into `EbookFulltext.chapters`, already converted from
    /// the server's 1-based `TocEntry.chapterIndex`. `nil` for a TOC entry
    /// that doesn't resolve to a parsed chapter (e.g. an endnote container
    /// dropped as zero-length).
    let chapterIndex: Int?
    /// True for the first row that leads to its chapter, the one that carries its name.
    var opensChapter = true
    /// Set when the row opens a heading inside its chapter.
    var heading: EbookFulltext.HeadingAnchor? = nil
}

enum ReaderTocFlattener {
    /// Builds display rows from `fulltext.toc` (indented by level) when
    /// present; falls back to a flat list of chapters — matching the
    /// pre-TOC behaviour exactly — when the parser didn't resolve a TOC
    /// (or the book has none).
    static func rows(toc: [EbookFulltext.TocEntry]?, chapters: [EbookFulltext.Chapter]) -> [ReaderTocRow] {
        if let toc, !toc.isEmpty {
            var opened: Set<Int> = []
            return flatten(toc, level: 0).map { row in
                guard let index = row.chapterIndex, chapters.indices.contains(index),
                      opened.insert(index).inserted else {
                    var row = row
                    row.opensChapter = false
                    return row
                }
                guard let name = chapters[index].customName else { return row }
                return ReaderTocRow(title: name, level: row.level, chapterIndex: index, heading: row.heading)
            }
        }
        return chapters.enumerated().map { offset, chapter in
            ReaderTocRow(title: chapter.displayTitle, level: 0, chapterIndex: offset)
        }
    }

    /// The one row marked as the current chapter: the deepest entry that opens it, since
    /// its parents also point at the same chapter. Given the reader's `fraction` of the chapter,
    /// the last row whose heading starts at or before it, so a subchapter being read is marked.
    static func currentRow(of chapter: Int, fraction: Double? = nil, in rows: [ReaderTocRow]) -> Int? {
        guard var current = rows.firstIndex(where: { $0.chapterIndex == chapter }) else { return nil }
        if let fraction {
            for (offset, row) in rows.enumerated() where row.chapterIndex == chapter && offset > current {
                if let position = row.heading?.position, position <= fraction { current = offset }
            }
            return current
        }
        while rows.indices.contains(current + 1) {
            let next = rows[current + 1]
            guard next.chapterIndex == chapter, next.level > rows[current].level,
                  (next.heading?.position ?? 0) <= 0.01 else { break }
            current += 1
        }
        return current
    }

    private static func flatten(_ entries: [EbookFulltext.TocEntry], level: Int) -> [ReaderTocRow] {
        entries.flatMap { entry -> [ReaderTocRow] in
            let row = ReaderTocRow(
                title: entry.title, level: level, chapterIndex: entry.chapterIndex.map { $0 - 1 },
                heading: entry.heading
            )
            return [row] + flatten(entry.children, level: level + 1)
        }
    }
}
