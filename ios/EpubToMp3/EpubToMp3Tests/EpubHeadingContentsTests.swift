import XCTest
#if os(macOS)
import AppKit
#endif
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// A one-document EPUB whose navigation does not divide the text lists its headings in the
/// contents, as Rust reports them, while the reader keeps one chapter per source file.
@MainActor
final class EpubHeadingContentsTests: XCTestCase {
    private let headings = ["Part One", "Part Two", "Part Three"]

    private func book() throws -> URL {
        let body = headings.map { title in
            "<h2>\(title)</h2>" + (1...30).map { "<p>Synthetic sentence \($0) under \(title).</p>" }.joined()
        }.joined()
        let nav = """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
        <nav epub:type="toc"><ol><li><a href="../book.xhtml">Whole book</a></li></ol></nav></body></html>
        """
        let url = try EpubFixture.createWithNavigation(documents: [(path: "book.xhtml",
            html: "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>\(body)</body></html>")], nav: nav)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testContentsListTheHeadingsOfAOneDocumentBook() throws {
        let reader = EpubFallbackParser.parse(url: try book(), bookId: "heading-contents")

        XCTAssertEqual(reader.chapters.count, 1)
        let rows = ReaderTocFlattener.rows(toc: reader.toc, chapters: reader.chapters)
        XCTAssertEqual(rows.map(\.title), headings)
        XCTAssertEqual(rows.map(\.chapterIndex), [0, 0, 0])
    }

    /// Reader text prepared by an older app lists only the old entry, so it is parsed again.
    func testPreparedTextWithoutHeadingContentsIsParsedAgain() throws {
        let parsed = EpubFallbackParser.parse(url: try book(), bookId: "heading-cache")
        let older = EbookFulltext(jobId: parsed.jobId, bookTitle: nil, bookAuthor: nil, chapters: parsed.chapters,
            toc: [.init(title: "Whole book", level: 1, chapterIndex: 1, children: [])])
        let id = "heading-cache-\(UUID().uuidString)"
        defer { LocalFulltextCache.evict(bookId: id) }

        LocalFulltextCache.save(older, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertNil(LocalFulltextCache.read(bookId: id))

        LocalFulltextCache.save(parsed, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertEqual(LocalFulltextCache.read(bookId: id)?.toc, parsed.toc)
    }

    /// A size-split edition: each chapter is a file with no heading or number, opening with a
    /// paragraph class used nowhere else, and the NCX names only the surrounding parts.
    private func splitBook() throws -> URL {
        let sentence = "<p class=\"body\">Synthetic sentence that is long enough to be narrated.</p>"
        let named = { (title: String) in "<p class=\"mid\">\(title)</p>" + sentence }
        let opening = { (number: Int) in
            "<p class=\"epi\">Synthetic epigraph \(number).</p><p class=\"first\">First words.</p>" + sentence
        }
        let bodies = [named("Front"), opening(1), opening(2), sentence, opening(3), opening(4), named("Notes")]
        let documents = bodies.enumerated().map { index, body in
            (path: "index_split_00\(index).xhtml",
             html: "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>\(body)</body></html>")
        }
        let points = [("Opening", 0), ("Book", 1), ("Notes", 6)].map { title, index in
            "<navPoint id=\"p\(index)\"><navLabel><text>\(title)</text></navLabel><content src=\"index_split_00\(index).xhtml\"/></navPoint>"
        }.joined()
        let url = try EpubFixture.createWithNavigation(documents: documents,
            ncx: "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap>\(points)</navMap></ncx>",
            navigationDirectory: "")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private let splitContents = ["Opening", "Book", "Chapter 2", "Chapter 3", "Chapter 4", "Notes"]

    func testContentsListTheUntitledChapterFilesTheNavigationSkips() throws {
        let url = try splitBook()
        let reader = EpubFallbackParser.parse(url: url, bookId: "split-contents")

        XCTAssertEqual(reader.chapters.count, 7)
        let rows = ReaderTocFlattener.rows(toc: reader.toc, chapters: reader.chapters)
        XCTAssertEqual(rows.map(\.title), splitContents)
        XCTAssertEqual(rows.map(\.chapterIndex), [0, 1, 2, 4, 5, 6])
        XCTAssertEqual(reader.chapters.map(\.name).enumerated().filter { $0.offset != 3 }.map(\.element), splitContents)
        // Conversion still maps one Rust chapter to one reader file.
        let book = try ConverterFFIAdapter().openBook(at: url)
        let map = try ReaderConversionChapterMap(reader: reader, metadata: book.metadataJSON)
        XCTAssertEqual(map.coreToReader.values.sorted(), [0, 1, 2, 4, 5, 6])
    }

    func testPreparedTextWithoutTheSplitChaptersIsParsedAgain() throws {
        let parsed = EpubFallbackParser.parse(url: try splitBook(), bookId: "split-cache")
        // What the previous app prepared: only the NCX entries, never checked with Rust.
        let older = EbookFulltext(jobId: parsed.jobId, bookTitle: nil, bookAuthor: nil, chapters: parsed.chapters,
            toc: [("Opening", 1), ("Book", 2), ("Notes", 7)].map {
                .init(title: $0.0, level: 1, chapterIndex: $0.1, children: [])
            })
        let id = "split-cache-\(UUID().uuidString)"
        defer { LocalFulltextCache.evict(bookId: id) }

        LocalFulltextCache.save(older, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertNil(LocalFulltextCache.read(bookId: id))

        LocalFulltextCache.save(parsed, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertEqual(LocalFulltextCache.read(bookId: id)?.toc, parsed.toc)
    }

#if os(iOS)
    func testChoosingAHeadingInTheIOSContentsShowsThatHeading() throws {
        let reader = EpubFallbackParser.parse(url: try book(), bookId: "heading-jump-ios")
        let harness = try NativeReaderTestHarness(chapters: reader.chapters)
        harness.installTeardown(in: self)
        harness.document.fulltext = reader
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.rootViewController = harness.controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        harness.showChapter(0)
        harness.controller.view.layoutIfNeeded()
        // The screen controller commits the page geometry on layout; the harness has no such controller.
        harness.text.layoutCommittedViewport()
        XCTAssertGreaterThan(harness.composition.scrollView.contentSize.height, harness.composition.scrollView.bounds.height)
        let rows = harness.document.tocRows
        XCTAssertEqual(rows.map(\.title), headings)
        let heading = try XCTUnwrap(rows.last?.heading)

        harness.position.revealHeading(heading, in: 0)

        let textView = harness.composition.textView
        let range = (textView.text as NSString).range(of: "Part Three\n")
        let glyphs = textView.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let line = textView.layoutManager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
            .offsetBy(dx: 0, dy: textView.textContainerInset.top)
        let visible = harness.composition.scrollView.bounds
        XCTAssertGreaterThan(visible.minY, 0, "the reader must leave the first page")
        XCTAssertTrue(line.minY >= visible.minY - 1 && line.maxY <= visible.maxY + 1,
                      "heading \(line.minY)-\(line.maxY) outside the page \(visible.minY)-\(visible.maxY)")
    }
#endif

#if os(macOS)
    func testChoosingAHeadingInTheMacContentsShowsThatHeading() throws {
        let reader = EpubFallbackParser.parse(url: try book(), bookId: "heading-jump")
        let harness = try NativeReaderTestHarness(chapters: reader.chapters)
        harness.installTeardown(in: self)
        harness.document.fulltext = reader
        let composition = harness.composition
        let size = NSSize(width: 900, height: 500)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = harness.controller
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        defer {
            composition.tocPopover.close()
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.showChapter(0)
        let contents = MacReaderContentsPresentation(
            document: harness.document, composition: composition, persistProgress: {},
            showChapter: { harness.showChapter($0) })
        let button = NSButton(frame: NSRect(x: 10, y: 10, width: 40, height: 24))
        harness.controller.view.addSubview(button)
        contents.showTOC(button)
        XCTAssertEqual(contents.numberOfRows(in: composition.chaptersTable), headings.count)
        guard contents.numberOfRows(in: composition.chaptersTable) == headings.count else { return }

        composition.chaptersTable.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)

        let textView = composition.textView
        let manager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        let heading = (textView.string as NSString).range(of: "Part Three\n")
        XCTAssertNotEqual(heading.location, NSNotFound)
        let line = manager.boundingRect(
            forGlyphRange: manager.glyphRange(forCharacterRange: heading, actualCharacterRange: nil), in: container)
            .offsetBy(dx: 0, dy: textView.textContainerOrigin.y)
        let visible = composition.contentScrollView.contentView.bounds
        XCTAssertGreaterThan(visible.minY, 0, "the reader must leave the first page")
        XCTAssertTrue(line.minY >= visible.minY - 1 && line.maxY <= visible.maxY + 1,
                      "heading \(line.minY)-\(line.maxY) outside the page \(visible.minY)-\(visible.maxY)")
    }
#endif
}
