import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

final class ReaderConversionChapterMapTests: XCTestCase {
    private func reader(_ paths: [String]) -> EbookFulltext {
        EbookFulltext(jobId: "fixture", bookTitle: "Fixture", bookAuthor: nil,
            chapters: paths.enumerated().map { position, path in
                .init(index: position + 1, name: "Same title", sourcePath: path,
                      text: "Body", html: nil, css: nil, charCount: 4, segments: nil)
            })
    }

    private func metadata(_ paths: [String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["chapters": paths.map { ["sourcePath": $0] }])
    }

    func testExtraReaderCoverAndSparseCoreChaptersDoNotShiftRequestedSource() throws {
        let map = try ReaderConversionChapterMap(
            reader: reader(["cover.xhtml", "title.xhtml", "one.xhtml", "two.xhtml", "three.xhtml"]),
            metadata: metadata(["title.xhtml", "one.xhtml", "three.xhtml"]))
        XCTAssertEqual(try map.corePosition(for: 2), 1)
        XCTAssertEqual(try map.readerPosition(for: 2), 4)
        XCTAssertThrowsError(try map.corePosition(for: 0))
        XCTAssertThrowsError(try map.corePosition(for: 3))
        XCTAssertThrowsError(try map.readerPosition(for: 3))
    }

    func testSameTitlesResolveBySourceAndReorderedStructuresFailSafely() throws {
        let map = try ReaderConversionChapterMap(reader: reader(["one.xhtml", "two.xhtml"]),
            metadata: metadata(["one.xhtml", "two.xhtml"]))
        XCTAssertEqual(try map.corePosition(for: 1), 1)
        XCTAssertThrowsError(try ReaderConversionChapterMap(reader: reader(["one.xhtml", "two.xhtml"]),
            metadata: metadata(["two.xhtml", "one.xhtml"])))
    }

    func testStaleAndAmbiguousStructuresFailBeforeSynthesis() throws {
        XCTAssertThrowsError(try ReaderConversionChapterMap(reader: reader(["old.xhtml"]),
            metadata: metadata(["new.xhtml"])))
        XCTAssertThrowsError(try ReaderConversionChapterMap(reader: reader(["same.xhtml", "same.xhtml"]),
            metadata: metadata(["same.xhtml"])))
        XCTAssertThrowsError(try ReaderConversionChapterMap(reader: reader(["same.xhtml"]),
            metadata: metadata(["same.xhtml", "same.xhtml"])))
        for json in [#"{"coreToReader":{"0":1,"1":1}}"#, #"{"coreToReader":{"0":-1}}"#,
                     #"{"coreToReader":{"1":0}}"#, #"{"coreToReader":{"0":2,"1":0}}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(ReaderConversionChapterMap.self, from: Data(json.utf8)))
        }
    }

    func testEventsManifestAndRelaunchKeepReaderAxisAndJobIdentity() throws {
        let map = try ReaderConversionChapterMap(reader: reader(["cover.xhtml", "one.xhtml", "two.xhtml"]),
            metadata: metadata(["one.xhtml", "two.xhtml"]))
        let restored = try JSONDecoder().decode(ReaderConversionChapterMap.self, from: JSONEncoder().encode(map))
        let event = Data(#"{"jobId":"active","chapterIndex":1,"engine":"system","voice":"Fixture"}"#.utf8)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: restored.event(event)) as? [String: Any])
        XCTAssertEqual(object["chapterIndex"] as? Int, 2)
        XCTAssertEqual(object["jobId"] as? String, "active")
        XCTAssertEqual(object["voice"] as? String, "Fixture")
        let manifest = Data(#"{"manifest":{"jobId":"active","chapters":[{"sourceIndex":1,"filename":"two.mp3"}]}}"#.utf8)
        let projected = try XCTUnwrap(JSONSerialization.jsonObject(with: restored.manifest(manifest)) as? [String: Any])
        let content = try XCTUnwrap(projected["manifest"] as? [String: Any])
        let chapters = try XCTUnwrap(content["chapters"] as? [[String: Any]])
        XCTAssertEqual(chapters.first?["sourceIndex"] as? Int, 2)
        XCTAssertEqual(content["jobId"] as? String, "active")
        XCTAssertThrowsError(try restored.event(Data(#"{"chapterIndex":99}"#.utf8)))
        XCTAssertThrowsError(try restored.manifest(Data(#"{"manifest":{"chapters":[{}]}}"#.utf8)))
    }

#if !APP_FOUNDATION_HOST_TESTS
    /// The Apple reader and the Rust conversion must agree on a one-document book with headings.
    func testListeningMapsAOneDocumentBookWhoseHeadingsHaveNoNavigation() async throws {
        let body = ["One", "Two"].map {
            "<h1>Part \($0)</h1><p>" + String(repeating: "A synthetic sentence for part \($0). ", count: 40) + "</p>"
        }.joined()
        let url = try EpubFixture.createWithNavigation(documents: [(path: "book.xhtml",
            html: "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>\(body)</body></html>")])
        defer { try? FileManager.default.removeItem(at: url) }
        let reader = EpubFallbackParser.parse(url: url, bookId: "headings")
        let metadata = try ConverterFFIAdapter().openBook(at: url).metadataJSON

        let map = try ReaderConversionChapterMap(reader: reader, metadata: metadata)

        XCTAssertEqual(try map.corePosition(for: 0), 0)
        XCTAssertEqual(try map.readerPosition(for: 0), 0)
    }

    /// A file split by size that the navigation never names must still be narrated from its own start.
    func testPlayOnASizeSplitFileTheNavigationSkipsStartsOnThatFile() throws {
        let documents = (0..<3).map { index in
            (path: "index_split_00\(index).xhtml",
             html: "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>"
                + String(repeating: "Synthetic sentence of part \(index). ", count: 20) + "</p></body></html>")
        }
        let points = [("Whole", 0), ("Notes", 2)].map { title, index in
            "<navPoint id=\"p\(index)\"><navLabel><text>\(title)</text></navLabel>"
                + "<content src=\"index_split_00\(index).xhtml\"/></navPoint>"
        }.joined()
        let url = try EpubFixture.createWithNavigation(documents: documents,
            ncx: "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap>\(points)</navMap></ncx>",
            navigationDirectory: "")
        defer { try? FileManager.default.removeItem(at: url) }

        let map = try RustConversionCoordinator.listeningChapterMap(bookURL: url)

        XCTAssertNil(map.listeningRedirect(from: 1), "Play must not jump past the second file")
        for position in 0..<3 {
            XCTAssertEqual(try map.readerPosition(for: map.corePosition(for: position)), position)
        }
    }
#endif
}
