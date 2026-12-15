import XCTest
@testable import EpubToMp3

/// The Rust reader book, adapted, must keep what the current Swift parser gives a book:
/// chapter numbering, source paths, titles, nested contents, CSS and footnotes. Saved positions
/// and caches key on these, so the adapter is wired into production only while this stays green.
final class ReaderBookAdapterEquivalenceTests: XCTestCase {
    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aTGUAAAAASUVORK5CYII=")!

    private func fixture() throws -> URL {
        let link = #"<link rel="stylesheet" href="../styles/book.css"/>"#
        let one = "<html><head>\(link)</head><body><h1>Um</h1><p id='start'>Primeiro capítulo com texto suficiente.</p>"
            + "<p>Veja a nota<a href='#n1'>1</a>.</p><img src='../images/dot.png' alt='x'/>"
            + "<aside id='n1'>Texto da nota um.</aside></body></html>"
        let two = "<html><head>\(link)</head><body><p id='sec'>Segundo capítulo com texto suficiente.</p></body></html>"
        let three = "<html><body><p>Terceiro capítulo com texto suficiente.</p></body></html>"
        let ncx = """
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
          <navPoint id="a"><navLabel><text>Parte Um</text></navLabel><content src="../Text/one.xhtml"/>
            <navPoint id="b"><navLabel><text>Seção Dois</text></navLabel><content src="../Text/two.xhtml#sec"/></navPoint>
          </navPoint>
          <navPoint id="c"><navLabel><text>Parte Três</text></navLabel><content src="../Text/three.xhtml"/></navPoint>
        </navMap></ncx>
        """
        return try EpubFixture.createWithNavigation(
            documents: [("Text/one.xhtml", one), ("Text/two.xhtml", two), ("Text/three.xhtml", three)],
            ncx: ncx,
            assets: [("images/dot.png", Self.png), ("styles/book.css", Data("p { text-align: justify; }".utf8))])
    }

    private func shape(_ entries: [EbookFulltext.TocEntry]) -> [String] {
        entries.flatMap { ["\($0.level)|\($0.title)|\($0.chapterIndex.map(String.init) ?? "-")"] + shape($0.children) }
    }

    func testAdaptedRustBookKeepsTheIdentityTheSwiftParserGives() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = EpubFallbackParser.parse(url: url, bookId: "b")
        let new = try ReaderBookAdapter.fulltext(url: url, bookId: "b")
        XCTAssertEqual(new.chapters.map(\.index), old.chapters.map(\.index))
        XCTAssertEqual(new.chapters.map(\.index), [1, 2, 3])
        XCTAssertEqual(new.chapters.map(\.sourcePath), old.chapters.map(\.sourcePath))
        XCTAssertEqual(new.chapters.map(\.name), old.chapters.map(\.name))
        XCTAssertEqual(new.bookTitle, old.bookTitle)
        XCTAssertEqual(shape(new.toc ?? []), shape(old.toc ?? []))
        XCTAssertEqual(shape(new.toc ?? []).count, 3)
        XCTAssertEqual(new.chapters.map { $0.css != nil }, old.chapters.map { $0.css != nil })
        XCTAssertTrue(new.chapters[0].css?.contains("text-align") == true)
        XCTAssertTrue(new.chapters[0].html?.contains("data:image/png;base64") == true)
        XCTAssertEqual(new.chapters[0].footnotes?.map(\.text), old.chapters[0].footnotes?.map(\.text))
    }
}
