import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

/// Maps PDFKit character positions to the exact Rust narration chapter axis.
/// Matching is ordered across physical pages, so repeated paragraphs cannot
/// resolve to an earlier occurrence. Unmapped/scanned pages fail closed.
struct PDFReadingAudioMap: Sendable {
    struct Chapter: Decodable, Sendable {
        let index: String
        let name: String
        let sourcePath: String
        let text: String
        func title(_ names: [Int: String]) -> String { Int(index).flatMap { names[$0] } ?? name }
        var startPage: Int? {
            Int(sourcePath.replacingOccurrences(of: "page-", with: "")).map { $0 - 1 }.flatMap { $0 >= 0 ? $0 : nil }
        }
    }
    struct Metadata: Decodable {
        let chapters: [Chapter]
        let skippedPages: Int?
        enum CodingKeys: String, CodingKey { case chapters, skippedPages = "skipped_pages" }
    }
    struct Anchor: Equatable {
        let chapterIndex: Int
        let sourceScalarOffset: Int
        fileprivate let chapterLength: Int
        var ratio: Double { Double(sourceScalarOffset) / Double(chapterLength) }
    }
    struct Page: Sendable {
        let chapterIndex: Int
        let displayOffsets: [Int]
        let chapterOffsets: [Int]
        let speechOffsets: [Int]
        let chapterLength: Int
    }
    let chapters: [Chapter]
    let pages: [Int: Page]
    /// Pages with nothing to narrate, such as an image cover or a blank page.
    private let textlessPages: Set<Int>
    /// Text-less pages that Rust left out of the narration.
    let skippedPages: Int
    /// Provisional chapter lengths for the playback timeline while narration is still streaming.
    var chapterEstimates: [Int: TimeInterval] {
        chapters.enumerated().reduce(into: [:]) { $0[$1.offset] = ChapterPlaybackTimeline.estimate(text: $1.element.text) }
    }
    var skippedPagesNotice: String? {
        guard skippedPages > 0 else { return nil }
        return skippedPages == 1 ? L10n.string("convert.pdfPagesSkipped.one")
            : L10n.string("convert.pdfPagesSkipped.many", skippedPages)
    }

    init(metadata: Data, pageTexts: [String]) throws {
        let decoded = try JSONDecoder().decode(Metadata.self, from: metadata)
        chapters = decoded.chapters
        skippedPages = decoded.skippedPages ?? 0
        let request = try JSONEncoder().encode(PlacementRequest(
            chapters: chapters.map { .init(sourcePath: $0.sourcePath, text: $0.text) }, pageTexts: pageTexts))
        let placed = try JSONDecoder().decode(PlacementResponse.self,
            from: ConverterFFIAdapter().pdfReadingMapJSON(request: request))
        pages = Dictionary(uniqueKeysWithValues: placed.pages.map { ($0.page, $0.expanded) })
        textlessPages = Set(placed.textlessPages)
    }

    func anchor(page: Int, character: Int = 0) -> Anchor? {
        guard let mapped = pages[page], mapped.chapterLength > 0,
              !mapped.displayOffsets.isEmpty else { return nil }
        // The nearest glyph at or after the touch; page order may differ from narration order.
        let index = mapped.displayOffsets.indices.filter { mapped.displayOffsets[$0] >= max(0, character) }
            .min { mapped.displayOffsets[$0] < mapped.displayOffsets[$1] } ?? mapped.displayOffsets.count - 1
        return Anchor(chapterIndex: mapped.chapterIndex, sourceScalarOffset: mapped.speechOffsets[index],
                      chapterLength: mapped.chapterLength)
    }

    /// Where "listen" starts for the page on screen: textless pages are passed over, while a page
    /// whose text does not match the narration still fails closed.
    func playbackAnchor(page: Int, character: Int = 0) -> Anchor? {
        var target = page
        while textlessPages.contains(target) { target += 1 }
        return anchor(page: target, character: target == page ? character : 0)
    }

    func displayRange(chapter: Int, range: NSRange) -> (page: Int, range: NSRange)? {
        guard range.location >= 0, range.length > 0 else { return nil }
        for (index, page) in pages.sorted(by: { $0.key < $1.key }) where page.chapterIndex == chapter {
            let matches = page.chapterOffsets.indices.filter { NSLocationInRange(page.chapterOffsets[$0], range) }
            guard let first = matches.first, let last = matches.last else { continue }
            let shown = page.displayOffsets[first...last]
            let start = shown.min()!, end = shown.max()! + 1
            return (index, NSRange(location: start, length: end - start))
        }
        return nil
    }

    func displayLocation(chapter: Int, character: Int) -> (page: Int, character: Int)? {
        // Estimated offsets may land on whitespace or punctuation, which the
        // alignment skips. Continue from the next mapped glyph in the chapter.
        var lastLocation: (page: Int, character: Int)?
        for (index, page) in pages.sorted(by: { $0.key < $1.key }) where page.chapterIndex == chapter {
            if let next = page.chapterOffsets.firstIndex(where: { $0 >= character }) {
                return (index, page.displayOffsets[next])
            }
            if let last = page.displayOffsets.last { lastLocation = (index, last) }
        }
        return lastLocation
    }

    private struct PlacementRequest: Encodable {
        struct Source: Encodable {
            let sourcePath: String
            let text: String
        }
        let chapters: [Source]
        let pageTexts: [String]
    }

    private struct PlacementResponse: Decodable {
        struct Placed: Decodable {
            let page: Int
            let chapterIndex: Int
            let chapterLength: Int
            /// `[display, chapter, speech, count]`: all three offsets grow by one along a run.
            let runs: [[Int]]

            var expanded: Page {
                var display: [Int] = [], chapter: [Int] = [], speech: [Int] = []
                for run in runs where run.count == 4 {
                    display += run[0]..<(run[0] + run[3])
                    chapter += run[1]..<(run[1] + run[3])
                    speech += run[2]..<(run[2] + run[3])
                }
                return Page(chapterIndex: chapterIndex, displayOffsets: display, chapterOffsets: chapter,
                            speechOffsets: speech, chapterLength: chapterLength)
            }
        }
        let pages: [Placed]
        let textlessPages: [Int]
    }
}

#if canImport(PDFKit)
extension PDFReadingAudioMap {
    /// What each page says: its text layer or, for a page without one, the stored OCR text that Rust
    /// narrates. OCR offsets do not point into the page, so such a page is turned to but not highlighted.
    static func pageTexts(of document: PDFDocument) -> [String] {
        let recognized = document.documentURL.map(PdfOcrPreparer.storedText) ?? [:]
        return (0..<document.pageCount).map { index in
            let text = document.page(at: index)?.string ?? ""
            guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
            return recognized[index + 1] ?? text
        }
    }

    /// Every page read by one of `workers` readers, in page order. A reader is only used by its
    /// own worker.
    static func readPages(count: Int, workers: Int, makeReader: () -> (Int) -> String) -> [String] {
        let read = makeReader()
        return (0..<count).map(read)
    }

    /// Reads the narration text and the page texts of a PDF, the two inputs of the map.
    static func readInputs(metadata: () -> Data?, pageTexts: () -> [String]) -> (metadata: Data?, pageTexts: [String]) {
        let results = ReadResults()
        withoutActuallyEscaping(metadata) { metadata in
            withoutActuallyEscaping(pageTexts) { pageTexts in
                // Each closure runs once, on one thread, and writes its own result.
                DispatchQueue.concurrentPerform(iterations: 2) { index in
                    if index == 0 { results.metadata = metadata() } else { results.pageTexts = pageTexts() }
                }
            }
        }
        return (results.metadata, results.pageTexts)
    }

    private final class ReadResults: @unchecked Sendable {
        var metadata: Data?
        var pageTexts: [String] = []
    }

    /// Takes seconds for a long book. Reads its own copy of the file, so it can run off the main thread
    /// while the shown document is in use.
    static func read(_ url: URL) -> PDFReadingAudioMap? {
        guard let document = PDFDocument(url: url) else { return nil }
        // Rust supplies the same native text used for narration.
        let inputs = readInputs(metadata: { try? ConverterFFIAdapter().openBook(at: url).metadataJSON },
                                pageTexts: { Self.pageTexts(of: document) })
        guard let metadata = inputs.metadata else { return nil }
        return try? PDFReadingAudioMap(metadata: metadata, pageTexts: inputs.pageTexts)
    }

    /// The position in `page.string` of the text touched at `point` (page space).
    /// `characterIndex(at:)` drifts from `page.string` line by line; a word's range does not.
    static func character(at point: CGPoint, on page: PDFPage) -> Int? {
        let index = page.characterIndex(at: point)
        guard index != NSNotFound, index >= 0 else { return nil }
        guard let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0 else { return index }
        let start = word.range(at: 0, on: page).location
        return start == NSNotFound ? index : start
    }
}
#endif
