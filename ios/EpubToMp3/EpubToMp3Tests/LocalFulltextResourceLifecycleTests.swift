import XCTest
@testable import EpubToMp3

/// M-02 lifecycle: resource files follow their book's payload and the warm cache is cost-bounded.
final class LocalFulltextResourceLifecycleTests: XCTestCase {
    private func uniqueId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    private func payload(_ id: String, images: [Data]) -> EbookFulltext {
        let resources = images.enumerated().map {
            EbookFulltext.Chapter.Resource(href: "i/\($0.offset).png", mediaType: "image/png",
                                           dataBase64: $0.element.base64EncodedString())
        }
        return EbookFulltext(jobId: id, bookTitle: "T", bookAuthor: "A", chapters: [
            .init(index: 1, name: "C", text: "Text", html: "<p>Text</p>", css: nil, charCount: 4,
                  segments: nil, resources: resources)
        ])
    }

    private func image(_ seed: UInt8) -> Data { Data(repeating: seed, count: 64 * 1_024) }

    func testEvictionRemovesTheBooksResourceFiles() throws {
        let id = uniqueId()
        LocalFulltextCache.save(payload(id, images: [image(1)]), bookId: id)
        let directory = try XCTUnwrap(LocalFulltextCache.resourceDirectory(bookId: id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        LocalFulltextCache.evict(bookId: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testResavingDropsFilesThePayloadNoLongerNames() throws {
        let id = uniqueId()
        defer { LocalFulltextCache.evict(bookId: id) }
        LocalFulltextCache.save(payload(id, images: [image(1), image(2)]), bookId: id)
        let directory = try XCTUnwrap(LocalFulltextCache.resourceDirectory(bookId: id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
        LocalFulltextCache.save(payload(id, images: [image(2)]), bookId: id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
    }

    func testPayloadWithAMissingImageFileIsAMissSoTheSourceIsReparsed() throws {
        let id = uniqueId()
        defer { LocalFulltextCache.evict(bookId: id) }
        LocalFulltextCache.save(payload(id, images: [image(1)]), bookId: id)
        let directory = try XCTUnwrap(LocalFulltextCache.resourceDirectory(bookId: id))
        try FileManager.default.removeItem(at: directory)
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        XCTAssertNil(LocalFulltextCache.read(bookId: id))
    }

    func testResourcePathCannotEscapeTheCacheDirectory() {
        XCTAssertNil(LocalFulltextCache.resourceData(relativePath: "../../etc/passwd"))
        XCTAssertNil(LocalFulltextCache.resourceData(relativePath: "a.resources/../b"))
    }

    func testWarmCacheCostCountsTextNotImageFiles() {
        let id = uniqueId()
        let large = payload(id, images: [Data(repeating: 9, count: 4 * 1_024 * 1_024)])
        let stored = LocalFulltextCache.externalizingResources(large, bookId: id)
        defer { LocalFulltextCache.evict(bookId: id) }
        XCTAssertLessThan(LocalFulltextCache.memoryCost(of: stored), 1_024)
        XCTAssertGreaterThan(LocalFulltextCache.memoryCost(of: large), 4 * 1_024 * 1_024)
        XCTAssertGreaterThan(LocalFulltextCache.memoryCostLimitBytes, 0)
    }
}
