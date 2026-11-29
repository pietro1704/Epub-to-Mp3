import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

enum ReaderBookSearch {
    struct Chapter: Sendable {
        let position: Int
        let text: String
    }

    static func firstRange(query: String, in text: String) -> NSRange? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let range = (text as NSString).range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
        return range.location == NSNotFound ? nil : range
    }

    static func candidates(query: String, chapters: [Chapter], startingAt position: Int,
                           isCancelled: () -> Bool = { false }) -> [Int] {
        guard !chapters.isEmpty else { return [] }
        let start = chapters.firstIndex { $0.position == position } ?? 0
        let order = Array(chapters[start...]) + Array(chapters[..<start])
        var matches: [Int] = []
        for chapter in order {
            guard !isCancelled() else { return [] }
            if firstRange(query: query, in: chapter.text) != nil { matches.append(chapter.position) }
        }
        return isCancelled() ? [] : matches
    }
}

#if canImport(PDFKit)
/// The first match of a PDF, found with PDFKit's asynchronous search so a long
/// document does not freeze the reader.
@MainActor
final class ReaderPDFSearch {
    private var observers: [NSObjectProtocol] = []
    private var continuation: CheckedContinuation<PDFSelection?, Never>?
    private let document: PDFDocument

    private init(document: PDFDocument) { self.document = document }

    /// Where a query first appears. A page found only through OCR has no selection to highlight.
    struct Hit {
        let page: PDFPage
        let selection: PDFSelection?
        /// For an OCR match, its UTF-16 range in the stored page text.
        var recognized: NSRange?
    }

    /// The earliest page with the query, in the PDF's own text or in the text OCR read from its image pages.
    static func firstHit(query: String, in document: PDFDocument) async -> Hit? {
        let selection = await firstMatch(query: query, in: document)
        guard !Task.isCancelled else { return nil }
        let native = selection?.pages.first.map { Hit(page: $0, selection: selection) }
        let recognized = document.documentURL.map(PdfOcrPreparer.storedText) ?? [:]
        let found = recognized.keys.sorted().lazy.compactMap { number in
            ReaderBookSearch.firstRange(query: query, in: recognized[number] ?? "").map { (number, $0) }
        }.first
        guard let (number, range) = found, let page = document.page(at: number - 1),
              native.map({ number - 1 < document.index(for: $0.page) }) ?? true else { return native }
        return Hit(page: page, selection: nil, recognized: range)
    }

    static func firstMatch(query: String, in document: PDFDocument) async -> PDFSelection? {
        let search = ReaderPDFSearch(document: document)
        return await withTaskCancellationHandler {
            await search.run(query)
        } onCancel: {
            Task { @MainActor in search.finish(nil) }
        }
    }

    private func run(_ query: String) async -> PDFSelection? {
        await withCheckedContinuation { continuation in
            guard !Task.isCancelled else { return continuation.resume(returning: nil) }
            self.continuation = continuation
            observe(.PDFDocumentDidFindMatch) { [weak self] in self?.finish($0) }
            observe(.PDFDocumentDidEndFind) { [weak self] _ in self?.finish(nil) }
            // A running search of the same document would report into this one.
            document.cancelFindString()
            document.beginFindString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
        }
    }

    private func observe(_ name: Notification.Name, _ handle: @escaping @MainActor (PDFSelection?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: document,
                                                                queue: .main) { note in
            let match = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection
            MainActor.assumeIsolated { handle(match) }
        })
    }

    private func finish(_ match: PDFSelection?) {
        guard let continuation else { return }
        self.continuation = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        document.cancelFindString()
        continuation.resume(returning: match)
    }
}
#endif
