import Foundation

/// Contents for a book whose navigation does not divide its text. Rust owns the rule that turns
/// headings into entries; this only places those entries on the reader's chapters, which stay
/// one per source file so that conversion keeps mapping onto them.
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
        }
        let chapters: [Chapter]
        let toc: [Entry]
    }

    /// Only a navigation with at most one entry can be replaced, so other books never pay for Rust.
    static func applies(to navigation: [EpubFallbackNavigation.Node]) -> Bool {
        navigation.count <= 1 && navigation.allSatisfy { $0.children.isEmpty }
    }

    /// `nil` unless every Rust entry points at a heading inside one of the reader's chapters.
    static func entries(url: URL, chapters: [EbookFulltext.Chapter]) -> [EbookFulltext.TocEntry]? {
        guard let book = try? ConverterFFIAdapter().openBook(at: url),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: book.metadataJSON),
              metadata.toc.count > 1 else { return nil }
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

    /// A payload prepared before heading contents existed has to be parsed again.
    static func isStale(_ payload: EbookFulltext) -> Bool {
        guard payload.headingContentsChecked == nil, (payload.toc?.count ?? 0) <= 1,
              payload.toc?.first?.children.isEmpty ?? true else { return false }
        var headings = 0
        return payload.chapters.contains { chapter in
            headings += (chapter.html?.lowercased().components(separatedBy: "</h").count ?? 1) - 1
            return headings > 1
        }
    }
}
