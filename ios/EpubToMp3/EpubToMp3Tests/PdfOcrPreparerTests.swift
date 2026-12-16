import PDFKit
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

    /// PDF-OCR-IMAGE-PAGES (c): a scanned page has no selectable text, so the narration is
    /// painted over the picture where OCR read the words.
    @MainActor
    func testNarrationIsPaintedOverAScannedPage() async throws {
        let url = try temporaryDirectory().appendingPathComponent("scan.pdf")
        try ScannedPdfFixture.write([.image("The lighthouse keeper counted seven grey boats.")], to: url)
        try await PdfOcrPreparer.vision().prepare(url)
        let suite = "pdf-scan-highlight-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defaults.set("scan-pdf", forKey: ReaderSessionState.currentlyReadingBookIDKey)
        defaults.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"scan-pdf","state":"finished","chapterIndexBase":1,"chapterProgress":[
                {"index":1,"status":"completed","downloadUrl":"file:///tmp/scan-pdf.mp3","textOffset":0}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
        let settings = AppSettings(defaults: defaults)
        settings.readerAudioTrackingEnabled = true
        let document = try XCTUnwrap(PDFDocument(url: url))
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        view.document = document
        let map = try PDFReadingAudioMap(metadata: try ConverterFFIAdapter().openBook(at: url).metadataJSON,
                                         pageTexts: PDFReadingAudioMap.pageTexts(of: document))
        let highlight = PDFNarrationHighlight(player: player, settings: settings,
            surface: .init(bookID: { "scan-pdf" }, pdfView: { view }, audioMap: { map }))
        highlight.observe()
        defer { highlight.stop() }
        let page = try XCTUnwrap(document.page(at: 0))
        let item = NSObject()
        for seconds in [1.0, 2.0] {
            player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: seconds, isOutputting: true,
                position: .init(chapterIndex: 0, seconds: seconds, duration: 10, sentenceID: nil,
                    itemSeconds: seconds, itemDuration: 10))
        }
        func marks() -> [CGRect] { page.annotations.filter { $0.userName == "narration-highlight" }.map(\.bounds) }
        let narrated = marks()
        XCTAssertFalse(narrated.isEmpty, "The narrated words of a scanned page must be marked")
        // The fixture writes one line near the top of a 612 x 792 page.
        for mark in narrated {
            XCTAssertTrue(CGRect(x: 60, y: 600, width: 500, height: 120).contains(mark), "\(mark)")
        }

        player.playbackPlayingChanged(false)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(marks(), narrated, "The paused words must stay marked")

        player.narrationJumps.send()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(marks(), [], "After a jump the old marks are removed")
    }

    /// An earlier build stored only the text. Showing the page reads it again for the word
    /// positions, and the narrated text must not change.
    @MainActor
    func testPageStoredWithoutPositionsGetsThemWhenShown() async throws {
        let url = try temporaryDirectory().appendingPathComponent("scan.pdf")
        try ScannedPdfFixture.write([.image("The lighthouse keeper counted seven grey boats.")], to: url)
        try await PdfOcrPreparer.vision().prepare(url)
        let text = PdfOcrPreparer.storedText(url)
        let sidecar = URL(fileURLWithPath: url.path + ".ocr.json")
        try JSONSerialization.data(withJSONObject: ["pages": ["1": try XCTUnwrap(text[1])]]).write(to: sidecar)
        XCTAssertTrue(PdfOcrPreparer.storedWords(url).isEmpty)
        let suite = "pdf-scan-upgrade-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        view.document = try XCTUnwrap(PDFDocument(url: url))
        let highlight = PDFNarrationHighlight(player: player, settings: AppSettings(defaults: defaults),
            surface: .init(bookID: { "scan-pdf" }, pdfView: { view }, audioMap: { nil }))

        highlight.observe()
        defer { highlight.stop() }
        // Vision took over 15 s on an overloaded hosted runner; the wait ends as soon as it stores.
        for _ in 0..<600 where PdfOcrPreparer.storedWords(url)[1] == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        let words = try XCTUnwrap(PdfOcrPreparer.storedWords(url)[1], "the shown page must gain positions")
        XCTAssertEqual(PdfOcrPreparer.storedText(url), text)
        let stored = try XCTUnwrap(text[1]) as NSString
        XCTAssertTrue(words.contains {
            stored.substring(with: NSRange(location: $0.start, length: $0.length)) == "lighthouse"
        }, "\(words)")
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
