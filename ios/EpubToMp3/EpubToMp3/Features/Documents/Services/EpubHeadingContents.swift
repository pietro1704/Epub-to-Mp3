import Foundation

/// Contents for a book whose navigation does not divide its text. Rust owns the rules that turn
/// headings, or chapter files the navigation skips, into entries; this only places those entries
/// on the reader's chapters, which stay one per source file so that conversion keeps mapping.
enum EpubHeadingContents {
    private struct Metadata: Decodable {
        struct Chapter: Decodable {
            let sourcePath: String
            let textChars: Int
            let anchors: [String: Int]?
        }
        struct Entry: Decodable {
            let title: String
            let level: Int
            let chapterIndex: Int?
            let fragment: String?
            let children: [Entry]?
        }
        let chapters: [Chapter]
        let toc: [Entry]
    }

    /// Only a navigation with at most one entry can be replaced, so other books never pay for Rust.
    static func applies(to navigation: [EpubFallbackNavigation.Node]) -> Bool {
        navigation.count <= 1 && navigation.allSatisfy { $0.children.isEmpty }
    }

    /// Rust needs this many chapter files outside the navigation before it lists them.
    private static let minimumUnlistedChapters = 3

    static func mayListSkippedFiles(chapterCount: Int, contentsCount: Int) -> Bool {
        chapterCount - contentsCount >= minimumUnlistedChapters
    }

    static func count(_ navigation: [EpubFallbackNavigation.Node]) -> Int {
        navigation.reduce(0) { $0 + 1 + count($1.children) }
    }

    private static func count(_ entries: [EbookFulltext.TocEntry]) -> Int {
        entries.reduce(0) { $0 + 1 + count($1.children) }
    }

    /// Rust's contents when it lists more files than the navigation does; `nil` otherwise.
    /// `navigationChapters` places the rows Rust leaves without a chapter, such as a page that
    /// holds only a picture: Rust has nothing to narrate there, but the reader still shows it.
    static func skippedFileEntries(url: URL, chapters: [EbookFulltext.Chapter], navigationCount: Int,
                                   navigationChapters: [String: Int]) -> [EbookFulltext.TocEntry]? {
        guard let metadata = metadata(url: url) else { return nil }
        var indices: [String: Int] = [:]
        for chapter in chapters {
            if let path = chapter.sourcePath { indices[EpubArchivePath.normalize(path)] = chapter.index }
        }
        func place(_ entries: [Metadata.Entry]) -> [EbookFulltext.TocEntry] {
            entries.map { entry in
                let source = entry.chapterIndex.flatMap { number in
                    metadata.chapters.indices.contains(number - 1) ? metadata.chapters[number - 1] : nil
                }
                return .init(title: entry.title, level: entry.level,
                             chapterIndex: source.flatMap { indices[EpubArchivePath.normalize($0.sourcePath)] }
                                 ?? navigationChapters[entry.title],
                             children: place(entry.children ?? []))
            }
        }
        let placed = place(metadata.toc)
        return count(placed) > navigationCount ? placed : nil
    }

    /// Where each contents link that points inside a chapter file lands, as a fraction of that
    /// chapter's text, keyed `path#fragment`. Rust owns the anchor offsets; `nil` without any.
    static func fragmentPositions(url: URL) -> [String: Double]? {
        guard let metadata = metadata(url: url) else { return nil }
        var positions: [String: Double] = [:]
        for chapter in metadata.chapters where chapter.textChars > 0 {
            let path = EpubArchivePath.normalize(chapter.sourcePath)
            for (fragment, offset) in chapter.anchors ?? [:] {
                positions["\(path)#\(fragment)"] = min(max(Double(offset) / Double(chapter.textChars), 0), 1)
            }
        }
        return positions.isEmpty ? nil : positions
    }

    private static func metadata(url: URL) -> Metadata? {
        guard let book = try? ConverterFFIAdapter.shared.openBook(at: url) else { return nil }
        return try? JSONDecoder().decode(Metadata.self, from: book.metadataJSON)
    }

    /// `nil` unless every Rust entry points at a heading inside one of the reader's chapters.
    static func entries(url: URL, chapters: [EbookFulltext.Chapter]) -> [EbookFulltext.TocEntry]? {
        guard let metadata = metadata(url: url), metadata.toc.count > 1 else { return nil }
        let entries = metadata.toc.compactMap { entry -> EbookFulltext.TocEntry? in
            guard let number = entry.chapterIndex, metadata.chapters.indices.contains(number - 1),
                  let fragment = entry.fragment else { return nil }
            let source = metadata.chapters[number - 1]
            guard let offset = source.anchors?[fragment], source.textChars > 0,
                  let chapter = chapters.first(where: {
                      $0.sourcePath.map(EpubArchivePath.normalize) == EpubArchivePath.normalize(source.sourcePath)
                  }) else { return nil }
            return .init(title: entry.title, level: entry.level, chapterIndex: chapter.index, children: [],
                         heading: .init(title: entry.title, position: Double(offset) / Double(source.textChars)))
        }
        return entries.count == metadata.toc.count ? entries : nil
    }

    /// Two rows that open the same chapter may be a parent and a subchapter inside its file.
    private static func sharesAChapter(_ entries: [EbookFulltext.TocEntry]) -> Bool {
        var seen: Set<Int> = []
        func visit(_ entries: [EbookFulltext.TocEntry]) -> Bool {
            entries.contains { entry in
                if let index = entry.chapterIndex, !seen.insert(index).inserted { return true }
                return visit(entry.children)
            }
        }
        return visit(entries)
    }

    private static func hasUnplacedRow(_ entries: [EbookFulltext.TocEntry]) -> Bool {
        entries.contains { $0.chapterIndex == nil || hasUnplacedRow($0.children) }
    }

    /// A payload prepared before heading contents existed has to be parsed again.
    static func isStale(_ payload: EbookFulltext) -> Bool {
        let epubChapters = payload.chapters.filter { $0.html != nil && $0.sourcePath != nil }
        if payload.splitContentsChecked == nil,
           mayListSkippedFiles(chapterCount: epubChapters.count, contentsCount: count(payload.toc ?? [])) {
            return true
        }
        if payload.fragmentContentsChecked == nil, !epubChapters.isEmpty, sharesAChapter(payload.toc ?? []) {
            return true
        }
        if payload.unplacedRowsChecked == nil, !epubChapters.isEmpty, hasUnplacedRow(payload.toc ?? []) {
            return true
        }
        guard payload.headingContentsChecked == nil, (payload.toc?.count ?? 0) <= 1,
              payload.toc?.first?.children.isEmpty ?? true else { return false }
        var headings = 0
        return payload.chapters.contains { chapter in
            headings += (chapter.html?.lowercased().components(separatedBy: "</h").count ?? 1) - 1
            return headings > 1
        }
    }
}
