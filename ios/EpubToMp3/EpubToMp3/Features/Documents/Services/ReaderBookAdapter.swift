import Foundation

/// Projects the Rust reader book (`converter_reader_book_json_v1`) onto the `EbookFulltext` the
/// Apple reader renders, keeping the identity saved positions and caches rely on: chapters are
/// numbered 1, 2, 3... in spine order (Rust's hierarchical ids are only used to resolve the
/// contents) and keep their `sourcePath`. Chapters without readable text are dropped, as
/// `EpubFallbackParser` drops them. Images stay inlined in the chapter markup as data URIs.
enum ReaderBookAdapter {
    private struct Book: Decodable {
        struct Chapter: Decodable {
            struct Footnote: Decodable { let number: String?; let text: String }
            let index: String
            let name: String
            let sourcePath: String
            let text: String
            let html: String
            let css: String
            let footnotes: [Footnote]?
            let noteLinks: [String]?
        }
        struct Entry: Decodable {
            let title: String
            let level: Int
            let chapterIndex: String?
            let children: [Entry]
        }
        let bookTitle: String?
        let bookAuthor: String?
        let chapters: [Chapter]
        let toc: [Entry]?
    }

    static func fulltext(json: Data, bookId: String) throws -> EbookFulltext {
        let book = try JSONDecoder().decode(Book.self, from: json)
        var numbers: [String: Int] = [:]
        var chapters: [EbookFulltext.Chapter] = []
        for source in book.chapters {
            let text = source.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let number = chapters.count + 1
            numbers[source.index] = number
            chapters.append(.init(
                index: number, name: source.name, sourcePath: source.sourcePath, text: text,
                html: source.html, css: source.css.isEmpty ? nil : source.css,
                charCount: text.count, segments: nil,
                footnotes: (source.footnotes ?? []).isEmpty ? nil
                    : source.footnotes?.map { .init(number: $0.number, text: $0.text) },
                noteLinks: (source.noteLinks ?? []).isEmpty ? nil : source.noteLinks))
        }
        func entries(_ items: [Book.Entry]) -> [EbookFulltext.TocEntry] {
            items.map { .init(title: $0.title, level: $0.level,
                              chapterIndex: $0.chapterIndex.flatMap { numbers[$0] },
                              children: entries($0.children)) }
        }
        let toc = entries(book.toc ?? [])
        return EbookFulltext(jobId: bookId, bookTitle: book.bookTitle, bookAuthor: book.bookAuthor,
                             chapters: chapters, toc: toc.isEmpty ? nil : toc)
    }

    static func fulltext(url: URL, bookId: String,
                         adapter: ConverterFFIAdapter = .shared) throws -> EbookFulltext {
        try fulltext(json: adapter.readerBookJSON(path: url.path), bookId: bookId)
    }
}
