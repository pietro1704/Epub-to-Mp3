#if os(macOS)
import AppKit
import PDFKit
import XCTest
@testable import EpubToMp3

/// MAC-PDF-SEARCH-ARROWS: on a PDF the search button and the arrow keys act on the PDF pages, as on iOS.
@MainActor
final class MacReaderPDFSearchAndArrowsTests: XCTestCase {
    func testArrowKeysTurnPDFPages() async throws {
        let (harness, pdf) = try await openPDF()
        XCTAssertEqual(pageIndex(of: pdf), 0)

        XCTAssertTrue(harness.text.handleKeyboardEvent(try key(124)))
        XCTAssertEqual(pageIndex(of: pdf), 1, "right arrow must show the next page")
        XCTAssertTrue(harness.text.handleKeyboardEvent(try key(124)))
        XCTAssertEqual(pageIndex(of: pdf), 2)
        XCTAssertTrue(harness.text.handleKeyboardEvent(try key(123)))
        XCTAssertEqual(pageIndex(of: pdf), 1, "left arrow must show the previous page")
    }

    func testSearchButtonFindsTextOnALaterPDFPage() async throws {
        try await assertSearch("harbor", finds: "harbor")
    }

    /// As in the EPUB search (`ReaderBookSearch`), accents do not have to be typed.
    func testPDFSearchIgnoresAccents() async throws {
        try await assertSearch("farol", finds: "faról")
    }

    /// A long PDF must not freeze the window while it is scanned.
    func testPDFSearchDoesNotScanOnTheCallingTurn() async throws {
        try await assertSearch("harbor", finds: "harbor") { pdf in
            XCTAssertNil(pdf.highlightedSelections, "the caller must get control back before the match is shown")
        }
    }

    /// PDF-OCR-IMAGE-PAGES (a): an image page has no text layer; its words are in the OCR sidecar.
    func testSearchFindsTextThatOnlyOCRRead() async throws {
        let (harness, pdf) = try await openPDF(ocr: ["3": "A zebra crossed the scanned page."])
        answerSearchPrompt(with: "zébra") {}

        harness.annotations.promptSearch()
        for _ in 0..<40 where pageIndex(of: pdf) != 2 { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertEqual(pageIndex(of: pdf), 2, "the reader must show the OCR page with the match")
        XCTAssertNil(pdf.window?.attachedSheet, "no 'no results' alert for a word OCR read")
    }

    /// A match on an image page is highlighted like one in the text layer.
    func testSearchResultOnAnOCRPageIsHighlighted() async throws {
        let word: [String: Any] = ["start": 2, "length": 5, "x": 0.1, "y": 0.5, "width": 0.2, "height": 0.1]
        let (harness, pdf) = try await openPDF(
            ocr: ["3": "A zebra crossed the scanned page."], boxes: ["3": [word]], imagePage: 3)
        answerSearchPrompt(with: "zebra") {}

        harness.annotations.promptSearch()
        func marks() -> [PDFAnnotation] {
            pdf.document?.page(at: 2)?.annotations.filter { $0.userName == "narration-highlight" } ?? []
        }
        for _ in 0..<40 where marks().isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertEqual(pageIndex(of: pdf), 2)
        XCTAssertEqual(marks().count, 1, "only the matched word is highlighted")
    }

    /// A PDF with no text layer at all can be listened to once OCR has read it.
    func testListeningStartsFromAFullyScannedPDFThatOCRRead() async throws {
        let sentences = ["The lighthouse keeper counted seven grey boats before breakfast.",
                         "A second boat crossed the quiet harbor late in the afternoon."]
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString).pdf")
        let sidecar = URL(fileURLWithPath: source.path + ".ocr.json")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: sidecar)
        }
        try ScannedPdfFixture.write(sentences.map { .image($0) }, to: source)
        for (index, sentence) in sentences.enumerated() {
            try ConverterFFIAdapter().setPdfOcrText(sentence, page: index + 1, at: source)
        }
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.controller.view.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.document.currentBookId = harness.id
        harness.document.fulltext = nil

        _ = await harness.text.showPDF(source)

        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        let anchor = try XCTUnwrap(pdf.audioMap?.playbackAnchor(page: 0), "no narration to listen to")
        let narration = pdf.audioMap?.chapters[anchor.chapterIndex].text.unicodeScalars
        let heard = String(String.UnicodeScalarView(try XCTUnwrap(narration).dropFirst(anchor.sourceScalarOffset)))
        XCTAssertTrue(heard.hasPrefix("The lighthouse keeper"), "listening starts at: \(heard.prefix(60))")
    }

    private func answerSearchPrompt(with query: String, answered: @escaping @MainActor () -> Void) {
        let answer = Timer(timeInterval: 0.2, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let content = NSApp.modalWindow?.contentView else { return }
                func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
                let views = descendants(content)
                guard let field = views.compactMap({ $0 as? NSTextField }).first(where: \.isEditable),
                      let confirm = views.compactMap({ $0 as? NSButton })
                        .first(where: { $0.title == L10n.string("common.ok") }) else { return NSApp.abortModal() }
                answered()
                field.stringValue = query
                confirm.performClick(nil)
            }
        }
        RunLoop.main.add(answer, forMode: .modalPanel)
    }

    private func assertSearch(_ query: String, finds word: String,
                              onReturn: (PDFView) -> Void = { _ in }) async throws {
        let (harness, pdf) = try await openPDF(words: ["lighthouse", "crossing", word])
        var prompted = false
        // `promptSearch` runs a modal alert; answer it from inside the modal run loop.
        answerSearchPrompt(with: query) { prompted = true }

        harness.annotations.promptSearch()
        onReturn(pdf)
        for _ in 0..<40 where pageIndex(of: pdf) != 2 { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertTrue(prompted, "the search button must ask for a query on a PDF")
        XCTAssertEqual(pageIndex(of: pdf), 2, "the reader must show the page with the first match")
        XCTAssertEqual(pdf.highlightedSelections?.first?.string?.lowercased(), word)
    }

    private func openPDF(words: [String] = ["lighthouse", "crossing", "harbor"],
                         ocr: [String: String] = [:], boxes: [String: Any] = [:],
                         imagePage: Int? = nil) async throws -> (NativeReaderTestHarness, PDFView) {
        let source = try PdfFixture.createMultiPage(pages: words.map {
            (heading: "Page about the \($0)", body: "The boat keeps following the coast on this synthetic page.")
        })
        addTeardownBlock { try? FileManager.default.removeItem(at: source) }
        if let imagePage {
            let document = try XCTUnwrap(PDFDocument(url: source))
            document.removePage(at: imagePage - 1)
            document.insert(PDFPage(), at: imagePage - 1)
            XCTAssertTrue(document.write(to: source))
        }
        if !ocr.isEmpty {
            let sidecar = URL(fileURLWithPath: source.path + ".ocr.json")
            try JSONSerialization.data(withJSONObject: ["pages": ocr, "words": boxes]).write(to: sidecar)
            addTeardownBlock { try? FileManager.default.removeItem(at: sidecar) }
        }
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        let size = NSSize(width: 900, height: 500)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = harness.controller
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { @MainActor in
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.document.currentBookId = harness.id
        // The app has no parsed book text for a PDF.
        harness.document.fulltext = nil
        let normalized = await harness.text.showPDF(source)
        XCTAssertEqual(normalized, false)
        // PDFKit keeps laying out after the document is assigned.
        try await Task.sleep(nanoseconds: 700_000_000)
        return (harness, try XCTUnwrap(harness.composition.contentScrollView.documentView as? PDFView))
    }

    private func pageIndex(of pdf: PDFView) -> Int? {
        pdf.currentPage.flatMap { page in pdf.document?.index(for: page) }
    }

    private func key(_ code: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, characters: "",
                                       charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }
}
#endif
