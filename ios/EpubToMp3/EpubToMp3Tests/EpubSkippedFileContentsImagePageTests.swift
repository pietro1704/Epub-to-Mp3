#if os(iOS) || os(macOS)
import XCTest
@testable import EpubToMp3

/// Contents completed with files the navigation skips must keep the rows the navigation already had.
final class EpubSkippedFileContentsImagePageTests: XCTestCase {
    private let pixel = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!

    func testSavedContentsWithADeadRowAreParsedAgainOnce() {
        let chapter = EbookFulltext.Chapter(index: 1, name: nil, sourcePath: "OEBPS/Text/title.xhtml", text: "x",
            html: "<html><body/></html>", css: nil, charCount: 1, segments: nil)
        var saved = EbookFulltext(jobId: "saved", bookTitle: nil, bookAuthor: nil, chapters: [chapter],
            toc: [.init(title: "Title page", level: 1, chapterIndex: nil, children: [])])
        saved.headingContentsChecked = true
        saved.splitContentsChecked = true
        XCTAssertTrue(EpubHeadingContents.isStale(saved))
        saved.unplacedRowsChecked = true
        XCTAssertFalse(EpubHeadingContents.isStale(saved), "A row the book itself leaves empty must not loop")
    }

    func testImageOnlyTitlePageRowKeepsItsDocument() throws {
        func page(_ body: String, title: String = "Fixture") -> String {
            "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(title)</title></head><body>\(body)</body></html>"
        }
        let body = String(repeating: "Running text with several plain words. ", count: 40)
        // A size-split edition: chapter files the NCX skips, each opening with its own paragraph class.
        let text = (1...5).map { number in
            (path: "Text/index_split_00\(number).xhtml",
             html: page("<div><p class=\"first\">Part \(number). \(body)</p><p class=\"body\">\(body)</p></div>"))
        }
        let ncx = """
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
          <navPoint id="t"><navLabel><text>Title page</text></navLabel><content src="Text/title.xhtml"/></navPoint>
          <navPoint id="a"><navLabel><text>Opening</text></navLabel><content src="Text/index_split_001.xhtml"/></navPoint>
        </navMap></ncx>
        """
        let source = try EpubFixture.createWithNavigation(
            documents: [(path: "Text/title.xhtml", html: page("<div><img src=\"../Images/title.png\" alt=\"\"/></div>"))] + text,
            ncx: ncx, assets: [(path: "Images/title.png", data: pixel)],
            navigationDirectory: "")
        defer { try? FileManager.default.removeItem(at: source) }

        let payload = EpubFallbackParser.parse(url: source, bookId: "skipped-files-image-page")
        let rows = ReaderTocFlattener.rows(toc: payload.toc, chapters: payload.chapters)

        XCTAssertGreaterThan(rows.count, 2, "The files the navigation skips are listed")
        XCTAssertEqual(payload.chapters.first?.sourcePath?.hasSuffix("title.xhtml"), true)
        XCTAssertEqual(rows.first?.title, "Title page")
        XCTAssertEqual(rows.first?.chapterIndex, 0, "The row must open the picture's own document")
    }
}
#endif
