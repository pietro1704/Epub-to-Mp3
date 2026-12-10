import Foundation
#if canImport(Vision)
import PDFKit
import Vision
#endif

/// Reads the image-only pages of a PDF with the platform OCR and hands the text to the Rust
/// core, which keeps it beside the book and reads it on every open. Pages already stored are
/// not read again; a page that fails or reads blank is skipped so the rest still opens.
struct PdfOcrPreparer: Sendable {
    let listPages: @Sendable (URL) throws -> [Int]
    let recognize: @Sendable (URL, Int) throws -> String
    let store: @Sendable (URL, Int, String) throws -> Void

    /// Returns how many pages were newly read. Only cancellation is an error: the open
    /// that follows reports an unreadable or still textless PDF itself.
    @discardableResult
    func prepare(_ url: URL, isCancelled: @escaping @Sendable () -> Bool = { false },
                 onPage: @escaping @Sendable (_ page: Int, _ total: Int) async -> Void = { _, _ in }) async throws -> Int {
        guard url.pathExtension.lowercased() == "pdf" else { return 0 }
        let work = Task.detached(priority: .userInitiated) { () throws -> Int in
            guard let pages = try? listPages(url) else { return 0 }
            let stored = Self.storedText(url)
            var read = 0
            let unread = pages.filter { stored[$0] == nil }
            for (index, page) in unread.enumerated() {
                try Task.checkCancellation()
                guard !isCancelled() else { throw CancellationError() }
                await onPage(index + 1, unread.count)
                guard !isCancelled() else { throw CancellationError() }
                if readPage(page, of: url) { read += 1 }
            }
            return read
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func readPage(_ page: Int, of url: URL) -> Bool {
        guard let text = try? recognize(url, page).trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return false }
        return (try? store(url, page, text)) != nil
    }

    /// Where a recognised word sits: a UTF-16 range of the stored page text and its box as
    /// fractions of the page as displayed, from the bottom-left (Rust `OcrWord`).
    struct Word: Codable, Equatable, Sendable {
        let start, length: Int
        let x, y, width, height: Double

        /// The box in `page` space, which ignores the page rotation.
        func bounds(in crop: CGRect, rotation: Int) -> CGRect {
            let (u, v) = (x, y)
            let unit: CGRect
            switch ((rotation % 360) + 360) % 360 {
            case 90: unit = CGRect(x: 1 - v - height, y: u, width: height, height: width)
            case 180: unit = CGRect(x: 1 - u - width, y: 1 - v - height, width: width, height: height)
            case 270: unit = CGRect(x: v, y: 1 - u - width, width: height, height: width)
            default: unit = CGRect(x: u, y: v, width: width, height: height)
            }
            return CGRect(x: crop.minX + unit.minX * crop.width, y: crop.minY + unit.minY * crop.height,
                          width: unit.width * crop.width, height: unit.height * crop.height)
        }
    }

    /// The word positions Rust keeps with the OCR text, by 1-based page.
    static func storedWords(_ url: URL) -> [Int: [Word]] {
        struct Sidecar: Decodable { let words: [String: [Word]]? }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: url.path + ".ocr.json")),
              let words = (try? JSONDecoder().decode(Sidecar.self, from: data))?.words else { return [:] }
        return Dictionary(words.compactMap { page, list in Int(page).map { ($0, list) } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// The text the Rust core keeps beside the book, by 1-based page.
    static func storedText(_ url: URL) -> [Int: String] {
        struct Sidecar: Decodable { let pages: [String: String] }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: url.path + ".ocr.json")),
              let sidecar = try? JSONDecoder().decode(Sidecar.self, from: data) else { return [:] }
        return Dictionary(sidecar.pages.compactMap { page, text in Int(page).map { ($0, text) } },
                          uniquingKeysWith: { first, _ in first })
    }
}

#if canImport(Vision)
extension PdfOcrPreparer {
    static func vision(adapter: ConverterFFIAdapter = ConverterFFIAdapter.shared) -> PdfOcrPreparer {
        let positions = RecognizedPositions()
        return PdfOcrPreparer(
            listPages: { try adapter.pdfImagePages(at: $0) },
            recognize: { url, page in
                // A mixed book tells its language; a pure scan has no text to tell it from.
                let bookLanguage = (try? adapter.bookLanguage(at: url))?.resolvedLanguage(userCorrection: nil)
                let read = try autoreleasepool {
                    try VisionPageReader.read(url, page: page, bookLanguage: bookLanguage)
                }
                positions.set(read.words, page: page)
                return read.text
            },
            store: { url, page, text in
                try adapter.setPdfOcrText(text, page: page, at: url)
                try adapter.setPdfOcrWords(positions.take(page: page), page: page, at: url)
            }
        )
    }
}

extension PdfOcrPreparer {
    /// An earlier build stored only the text of a scanned page. Reads the page again and keeps
    /// the word positions on that text, which stays as it is: the narration offsets point into it.
    static func addVisionPositions(to url: URL, page: Int,
                                   adapter: ConverterFFIAdapter = ConverterFFIAdapter.shared) async -> Bool {
        await Task.detached(priority: .utility) {
            guard let stored = storedText(url)[page] else { return false }
            let bookLanguage = (try? adapter.bookLanguage(at: url))?.resolvedLanguage(userCorrection: nil)
            guard let read = try? autoreleasepool(invoking: {
                try VisionPageReader.read(url, page: page, bookLanguage: bookLanguage)
            }) else { return false }
            let words = aligned(read.words, of: read.text, to: stored)
            return !words.isEmpty && (try? adapter.setPdfOcrWords(words, page: page, at: url)) != nil
        }.value
    }

    /// Moves each word's range from the new reading to its next occurrence in the stored text.
    private static func aligned(_ words: [Word], of text: String, to stored: String) -> [Word] {
        let (source, target) = (text as NSString, stored as NSString)
        var cursor = 0
        return words.compactMap { word in
            let value = source.substring(with: NSRange(location: word.start, length: word.length))
            let found = target.range(of: value, range: NSRange(location: cursor, length: target.length - cursor))
            guard found.location != NSNotFound else { return nil }
            cursor = NSMaxRange(found)
            return Word(start: found.location, length: found.length,
                        x: word.x, y: word.y, width: word.width, height: word.height)
        }
    }
}

/// Carries one page's word positions from recognition to storage.
private final class RecognizedPositions: @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [Int: [PdfOcrPreparer.Word]] = [:]
    func set(_ words: [PdfOcrPreparer.Word], page: Int) { lock.withLock { pages[page] = words } }
    func take(page: Int) -> [PdfOcrPreparer.Word] { lock.withLock { pages.removeValue(forKey: page) ?? [] } }
}

/// Renders one PDF page and reads it with the on-device Vision recognizer (blocking).
enum VisionPageReader {
    private static let targetWidth: CGFloat = 1600

    static func read(_ url: URL, page number: Int, bookLanguage: String?) throws
        -> (text: String, words: [PdfOcrPreparer.Word]) {
        guard let page = PDFDocument(url: url)?.page(at: number - 1), let image = render(page) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = try request.supportedRecognitionLanguages()
        let languages = recognitionLanguages(bookLanguage: bookLanguage, supported: supported)
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return positioned((request.results ?? []).compactMap { $0.topCandidates(1).first },
                          imageShare: visibleShare(of: page, imageHeight: image.height))
    }

    /// Joins the lines as stored (trimmed) and places each word on that text.
    private static func positioned(_ lines: [VNRecognizedText], imageShare: Double)
        -> (text: String, words: [PdfOcrPreparer.Word]) {
        var text = ""
        var words: [PdfOcrPreparer.Word] = []
        for line in lines {
            let content = line.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            if !text.isEmpty { text += "\n" }
            let lineStart = text.utf16.count
            text += content
            let source = line.string
            let leading = source.range(of: content)?.lowerBound ?? source.startIndex
            source.enumerateSubstrings(in: source.startIndex..., options: .byWords) { _, range, _, _ in
                guard let box = (try? line.boundingBox(for: range))?.boundingBox else { return }
                let range = NSRange(range, in: source)
                let offset = range.location - NSRange(source.startIndex..<leading, in: source).length
                words.append(.init(start: lineStart + offset, length: range.length,
                                   x: box.minX, y: box.minY * imageShare,
                                   width: box.width, height: box.height * imageShare))
            }
        }
        return (text, words)
    }

    /// The part of the page height the bitmap covers; less than 1 only for very tall pages.
    private static func visibleShare(of page: PDFPage, imageHeight: Int) -> Double {
        let size = displayedSize(page)
        return Double(imageHeight) / Double(size.height * targetWidth / size.width)
    }

    private static func displayedSize(_ page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .cropBox)
        return page.rotation % 180 != 0 ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
    }

    /// The book language first, then pt-BR, limited to what this system's recognizer reads.
    static func recognitionLanguages(bookLanguage: String?, supported: [String]) -> [String] {
        func primary(_ tag: String) -> String { tag.split(separator: "-").first.map { $0.lowercased() } ?? "" }
        var result: [String] = []
        for language in [bookLanguage, "pt-BR", "en-US"].compactMap({ $0 }) {
            let match = supported.first { $0.caseInsensitiveCompare(language) == .orderedSame }
                ?? supported.first { primary($0) == primary(language) }
            if let match, !result.contains(match) { result.append(match) }
        }
        return result
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let size = displayedSize(page)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = targetWidth / size.width
        // A very tall page must not allocate an unbounded bitmap.
        let height = min(max(size.height * scale, 1), targetWidth * 4)
        guard let context = CGContext(
            data: nil, width: Int(targetWidth), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: targetWidth, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }
}
#endif
