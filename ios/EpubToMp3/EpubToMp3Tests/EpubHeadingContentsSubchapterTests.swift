import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// A contents entry that points at `file#fragment` inside a chapter file opens that spot, not the
/// start of the file (TOC-SUBCHAPTER-JUMP-20261207). The fixture mirrors an editor-generated
/// navigation: a chapter entry with subchapters that all live in the same spine document.
@MainActor
extension EpubHeadingContentsTests {
    private func subchapterBook() throws -> URL {
        let section = { (id: String, title: String) in
            "<h3 id=\"\(id)\">\(title)</h3>"
                + (1...25).map { "<p>Synthetic sentence \($0) under \(title).</p>" }.joined()
        }
        let first = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h2 id=\"top\">Chapter One</h2>"
            + (1...25).map { "<p>Synthetic opening sentence \($0).</p>" }.joined()
            + section("sub_a", "Sub A") + section("sub_b", "Sub B") + "</body></html>"
        let second = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h2>Chapter Two</h2>"
            + (1...25).map { "<p>Synthetic second sentence \($0).</p>" }.joined() + "</body></html>"
        func point(_ id: String, _ title: String, _ src: String, _ children: String = "") -> String {
            "<navPoint id=\"\(id)\"><navLabel><text>\(title)</text></navLabel><content src=\"\(src)\"/>\(children)</navPoint>"
        }
        let points = point("p1", "Chapter One", "one.xhtml#top",
                           point("p2", "Sub A", "one.xhtml#sub_a") + point("p3", "Sub B", "one.xhtml#sub_b"))
            + point("p4", "Chapter Two", "two.xhtml")
        let url = try EpubFixture.createWithNavigation(
            documents: [(path: "one.xhtml", html: first), (path: "two.xhtml", html: second)],
            ncx: "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap>\(points)</navMap></ncx>",
            navigationDirectory: "")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSubchapterEntriesCarryTheirPositionInsideTheChapter() throws {
        let reader = EpubFallbackParser.parse(url: try subchapterBook(), bookId: "subchapter-contents")

        XCTAssertEqual(reader.chapters.count, 2)
        let rows = ReaderTocFlattener.rows(toc: reader.toc, chapters: reader.chapters)
        XCTAssertEqual(rows.map(\.title), ["Chapter One", "Sub A", "Sub B", "Chapter Two"])
        XCTAssertEqual(rows.map(\.chapterIndex), [0, 0, 0, 1])
        let first = try XCTUnwrap(rows[1].heading?.position, "Sub A must open inside its chapter, not at its start")
        let second = try XCTUnwrap(rows[2].heading?.position)
        XCTAssertTrue((0.2...0.45).contains(first), "Sub A sits about a third into the chapter, got \(first)")
        XCTAssertTrue((0.55...0.8).contains(second), "Sub B sits about two thirds in, got \(second)")
        XCTAssertNil(rows[3].heading, "A row without a fragment opens its chapter start")
    }

    func testContentsHighlightFollowsTheSubchapterBeingRead() throws {
        let reader = EpubFallbackParser.parse(url: try subchapterBook(), bookId: "subchapter-highlight")
        let rows = ReaderTocFlattener.rows(toc: reader.toc, chapters: reader.chapters)

        XCTAssertEqual(ReaderTocFlattener.currentRow(of: 0, fraction: 0.05, in: rows), 0)
        XCTAssertEqual(ReaderTocFlattener.currentRow(of: 0, fraction: 0.5, in: rows), 1,
                       "Reading inside Sub A must mark Sub A, not the chapter start")
        XCTAssertEqual(ReaderTocFlattener.currentRow(of: 0, fraction: 0.9, in: rows), 2)
        XCTAssertEqual(ReaderTocFlattener.currentRow(of: 1, fraction: 0.5, in: rows), 3)
    }

    /// Prepared text from an app that dropped the fragments has to be parsed again.
    func testPreparedTextWithoutSubchapterPositionsIsParsedAgain() throws {
        let parsed = EpubFallbackParser.parse(url: try subchapterBook(), bookId: "subchapter-cache")
        let older = EbookFulltext(jobId: parsed.jobId, bookTitle: nil, bookAuthor: nil, chapters: parsed.chapters,
            toc: [.init(title: "Chapter One", level: 1, chapterIndex: 1, children: [
                .init(title: "Sub A", level: 2, chapterIndex: 1, children: []),
                .init(title: "Sub B", level: 2, chapterIndex: 1, children: []),
            ]), .init(title: "Chapter Two", level: 1, chapterIndex: 2, children: [])])
        let id = "subchapter-cache-\(UUID().uuidString)"
        defer { LocalFulltextCache.evict(bookId: id) }

        LocalFulltextCache.save(older, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertNil(LocalFulltextCache.read(bookId: id))

        LocalFulltextCache.save(parsed, bookId: id)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertEqual(LocalFulltextCache.read(bookId: id)?.toc, parsed.toc)
    }
}
