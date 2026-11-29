import XCTest
@testable import EpubToMp3

/// PDF-OCR-IMAGE-PAGES, Apple part: Vision reads image-only pages and Rust narrates them.
final class PdfOcrPreparerTests: XCTestCase {
    func testStoredBlankAndFailingPagesDoNotStopTheOthers() async throws {
        let directory = try temporaryDirectory()
        let book = directory.appendingPathComponent("book.pdf")
        try Data(#"{"pages":{"1":"already read"}}"#.utf8)
            .write(to: URL(fileURLWithPath: book.path + ".ocr.json"))
        let stored = Recorder()
        let preparer = PdfOcrPreparer(
            listPages: { _ in [1, 2, 3, 4] },
            recognize: { _, page in
                if page == 2 { throw CocoaError(.fileReadUnknown) }
                return page == 3 ? "   " : " page \(page) "
            },
            store: { _, page, text in stored.add("\(page):\(text)") })

        let read = try await preparer.prepare(book)

        XCTAssertEqual(read, 1)
        XCTAssertEqual(stored.values, ["4:page 4"])
    }

    /// PDF-OCR-IMAGE-PAGES (b): the wait shows which page is being read.
    func testEachPageToReadIsReportedBeforeItIsRead() async throws {
        let book = try temporaryDirectory().appendingPathComponent("book.pdf")
        try Data(#"{"pages":{"1":"already read"}}"#.utf8)
            .write(to: URL(fileURLWithPath: book.path + ".ocr.json"))
        let seen = Recorder()
        let preparer = PdfOcrPreparer(
            listPages: { _ in [1, 4, 7] },
            recognize: { _, page in seen.add("read \(page)"); return "text" },
            store: { _, _, _ in })

        try await preparer.prepare(book, onPage: { page, total in seen.add("\(page) of \(total)") })

        XCTAssertEqual(seen.values, ["1 of 2", "read 4", "2 of 2", "read 7"])
    }

    func testPageRecognitionIsShownByThePendingJobAndTheConversionScreen() async throws {
        let event = RustConversionCoordinator.ConversionProgressEvent.recognizing(jobID: "job", page: 2, total: 5)
        let pending = JobSnapshot.listeningPending(jobID: "job", bookTitle: "Book", bookAuthor: nil, chapters: [])
        let expected = L10n.string("convert.recognizingPage", 2, 5)
        XCTAssertTrue(expected.contains("2") && expected.contains("5"), expected)

        let shown = event.updating(pending)

        XCTAssertEqual(shown.preparationDetail, expected)
        XCTAssertEqual(shown.state, "running")
        XCTAssertEqual(shown.chaptersTotal, pending.chaptersTotal)
    }

    func testCancelledListeningStopsBeforeTheNextPage() async throws {
        let preparer = PdfOcrPreparer(
            listPages: { _ in [1] },
            recognize: { _, _ in XCTFail("No page is read after cancellation"); return "" },
            store: { _, _, _ in })
        let book = try temporaryDirectory().appendingPathComponent("book.pdf")

        do {
            _ = try await preparer.prepare(book) { true }
            XCTFail("A cancelled preparation must not report success")
        } catch is CancellationError {}
    }

    func testOtherFormatsAreNotRead() async throws {
        let preparer = PdfOcrPreparer(
            listPages: { _ in XCTFail("An EPUB has no image pages to list"); return [] },
            recognize: { _, _ in "" }, store: { _, _, _ in })

        let read = try await preparer.prepare(URL(fileURLWithPath: "/fixture-only/book.epub"))

        XCTAssertEqual(read, 0)
    }

    func testVisionTextOfAnImagePageReachesTheRustNarration() async throws {
        let source = try temporaryDirectory().appendingPathComponent("mixed.pdf")
        try ScannedPdfFixture.write([
            .text("The first page of this book already has text that can be selected and narrated."),
            .image("The lighthouse keeper counted seven grey boats before breakfast."),
        ], to: source)
        let adapter = ConverterFFIAdapter()
        XCTAssertEqual(try adapter.pdfImagePages(at: source), [2])

        let read = try await PdfOcrPreparer.vision(adapter: adapter).prepare(source)

        XCTAssertEqual(read, 1)
        let metadata = String(decoding: try adapter.openBook(at: source).metadataJSON, as: UTF8.self)
        XCTAssertTrue(metadata.contains("lighthouse keeper"), metadata)
        let again = try await PdfOcrPreparer.vision(adapter: adapter).prepare(source)
        XCTAssertEqual(again, 0)
    }

    #if os(macOS)
    func testListeningFromAnOCRPageStartsAtThatPage() throws {
        let source = try temporaryDirectory().appendingPathComponent("mixed.pdf")
        try ScannedPdfFixture.write([
            .text("The first page of this book already has text that can be selected and narrated."),
            .image("The lighthouse keeper counted seven grey boats before breakfast."),
            .text("The last page can also be selected, and it closes this short synthetic book."),
        ], to: source)
        try ConverterFFIAdapter().setPdfOcrText(
            "The lighthouse keeper counted seven grey boats before breakfast.", page: 2, at: source)

        let map = try XCTUnwrap(MacReaderPDFView.narrationMap(of: source))

        let anchor = try XCTUnwrap(map.playbackAnchor(page: 1))
        let narration = map.chapters[anchor.chapterIndex].text.unicodeScalars
        let heard = String(String.UnicodeScalarView(narration.dropFirst(anchor.sourceScalarOffset)))
        XCTAssertTrue(heard.hasPrefix("The lighthouse keeper"), "listening starts at: \(heard.prefix(60))")
    }
    #endif

    func testRecognitionLanguagesPreferTheBookThenPortuguese() {
        let supported = ["en-US", "fr-FR", "pt-BR", "es-ES"]
        XCTAssertEqual(VisionPageReader.recognitionLanguages(bookLanguage: "es", supported: supported),
                       ["es-ES", "pt-BR", "en-US"])
        XCTAssertEqual(VisionPageReader.recognitionLanguages(bookLanguage: nil, supported: supported),
                       ["pt-BR", "en-US"])
        XCTAssertEqual(VisionPageReader.recognitionLanguages(bookLanguage: "pt-BR", supported: ["en-US"]),
                       ["en-US"])
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PdfOcr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var values: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }
}
