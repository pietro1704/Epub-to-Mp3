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
        let placed = try PlacementResponse(ConverterFFIAdapter.shared.pdfReadingMapJSON(request: request))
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

    /// The part of `range` (chapter text) that one page shows. A passage that crosses pages is given on the
    /// page that holds `character`, the chapter offset being spoken; without it, on its first page.
    func displayRange(chapter: Int, range: NSRange, spokenAt character: Int? = nil) -> (page: Int, range: NSRange)? {
        guard range.location >= 0, range.length > 0 else { return nil }
        var found: (page: Int, range: NSRange)?
        for (index, page) in pages.sorted(by: { $0.key < $1.key }) where page.chapterIndex == chapter {
            let matches = page.chapterOffsets.indices.filter { NSLocationInRange(page.chapterOffsets[$0], range) }
            guard let first = matches.first, let last = matches.last else {
                if found == nil { continue } else { break }
            }
            let shown = page.displayOffsets[first...last]
            let start = shown.min()!, end = shown.max()! + 1
            found = (index, NSRange(location: start, length: end - start))
            // The narration is already past this page's part: the rest of the passage is on the next page.
            guard let character, matches.allSatisfy({ page.chapterOffsets[$0] < character }) else { break }
        }
        return found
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

    /// Read with `JSONSerialization`: a long book has hundreds of thousands of runs, which take
    /// seconds through `Codable`.
    private struct PlacementResponse {
        struct Placed {
            let page: Int
            let chapterIndex: Int
            let chapterLength: Int
            /// `[display, chapter, speech, count]`: all three offsets grow by one along a run.
            let runs: [[Int]]

            var expanded: Page {
                let valid = runs.filter { $0.count == 4 && $0[3] > 0 }
                let length = valid.reduce(0) { $0 + $1[3] }
                func column(_ column: Int) -> [Int] {
                    [Int](unsafeUninitializedCapacity: length) { buffer, filled in
                        for run in valid {
                            for step in 0..<run[3] {
                                buffer[filled] = run[column] + step
                                filled += 1
                            }
                        }
                    }
                }
                return Page(chapterIndex: chapterIndex, displayOffsets: column(0), chapterOffsets: column(1),
                            speechOffsets: column(2), chapterLength: chapterLength)
            }
        }
        let pages: [Placed]
        let textlessPages: [Int]

        init(_ data: Data) throws {
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entries = root["pages"] as? [[String: Any]],
                  let textless = root["textlessPages"] as? [Int] else { throw CocoaError(.coderReadCorrupt) }
            pages = try entries.map { entry in
                guard let page = entry["page"] as? Int, let chapterIndex = entry["chapterIndex"] as? Int,
                      let chapterLength = entry["chapterLength"] as? Int,
                      let runs = entry["runs"] as? [[Int]] else { throw CocoaError(.coderReadCorrupt) }
                return Placed(page: page, chapterIndex: chapterIndex, chapterLength: chapterLength, runs: runs)
            }
            textlessPages = textless
        }
    }
}

#if canImport(PDFKit)
extension PDFReadingAudioMap {
    /// What each page says: its text layer or, for a page without one, the stored OCR text that Rust
    /// narrates. OCR offsets do not point into the page, so such a page is turned to but not highlighted.
    static func pageTexts(of document: PDFDocument) -> [String] {
        let recognized = document.documentURL.map(PdfOcrPreparer.storedText) ?? [:]
        return textLayers(of: document).enumerated().map { index, text in
            guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
            return recognized[index + 1] ?? text
        }
    }

    /// Every page read by one of `workers` readers, in page order. A reader is only used by its
    /// own worker.
    static func readPages(count: Int, workers: Int, makeReader: () -> (Int) -> String) -> [String] {
        let workers = max(1, min(workers, count))
        let readers = (0..<workers).map { _ in makeReader() }
        let results = ReadResults()
        results.pageTexts = Array(repeating: "", count: count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            for page in stride(from: worker, to: count, by: workers) {
                let text = autoreleasepool { readers[worker](page) }
                lock.lock()
                results.pageTexts[page] = text
                lock.unlock()
            }
        }
        return results.pageTexts
    }

    /// PDFKit extracts one page at a time per document, so a long file is opened once per thread.
    private static func textLayers(of document: PDFDocument) -> [String] {
        let count = document.pageCount
        let workers = min(4, ProcessInfo.processInfo.activeProcessorCount)
        if count >= 32, workers > 1, let url = document.documentURL {
            let copies = (0..<workers).compactMap { _ in PDFDocument(url: url) }
            if copies.count == workers, copies.allSatisfy({ !$0.isLocked && $0.pageCount == count }) {
                var unused = copies
                return readPages(count: count, workers: workers) {
                    let copy = unused.removeLast()
                    return { copy.page(at: $0)?.string ?? "" }
                }
            }
        }
        return (0..<count).map { document.page(at: $0)?.string ?? "" }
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
        let inputs = readInputs(metadata: { try? ConverterFFIAdapter.shared.openBook(at: url).metadataJSON },
                                pageTexts: { Self.pageTexts(of: document) })
        guard let metadata = inputs.metadata else { return nil }
        return try? PDFReadingAudioMap(metadata: metadata, pageTexts: inputs.pageTexts)
    }

    /// The position in `page.string` of the text touched at `point` (page space).
    /// `characterIndex(at:)` drifts from `page.string` line by line; a word's range does not.
    /// A finger often lands a few points off the glyphs, so the closest text within reach counts.
    /// A plain tap passes `reach: [0]`, so tapping beside the text keeps its page and chrome actions.
    static func character(at point: CGPoint, on page: PDFPage, reach: [CGFloat] = [0, 6, 12]) -> Int? {
        for distance in reach {
            for (dx, dy) in [(0, 1), (0, -1), (-1, 0), (1, 0)] as [(CGFloat, CGFloat)] {
                let near = CGPoint(x: point.x + dx * distance, y: point.y + dy * distance)
                if let found = glyph(at: near, on: page) { return found }
                if distance == 0 { break }
            }
        }
        return nil
    }

    private static func glyph(at point: CGPoint, on page: PDFPage) -> Int? {
        let index = page.characterIndex(at: point)
        guard index != NSNotFound, index >= 0 else { return nil }
        guard let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0 else { return index }
        let start = word.range(at: 0, on: page).location
        return start == NSNotFound ? index : start
    }
}
#endif
