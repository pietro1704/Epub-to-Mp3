import XCTest
@testable import EpubToMp3

/// M-02: image bytes live in files next to the prepared-reader payload, never inside it.
@MainActor
final class LocalFulltextResourceStorageTests: XCTestCase {
    private static let imageBytes = 4 * 1_024 * 1_024
    private static let imageCount = 40

    private func uniqueId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    /// A distinct image per index so content addressing cannot hide a payload that keeps the bytes.
    private func imageData(_ index: Int, size: Int = imageBytes) -> Data {
        var data = Data(repeating: UInt8(truncatingIfNeeded: index &* 7 &+ 3), count: size)
        data.replaceSubrange(0..<4, with: withUnsafeBytes(of: UInt32(index).bigEndian) { Data($0) })
        return data
    }

    private func payload(_ id: String, images: Int, size: Int = imageBytes) -> EbookFulltext {
        let resources = (0..<images).map {
            EbookFulltext.Chapter.Resource(
                href: "images/\($0).png", mediaType: "image/png",
                dataBase64: imageData($0, size: size).base64EncodedString())
        }
        let html = (0..<images).map { "<p><img src=\"images/\($0).png\"/></p>" }.joined()
        return EbookFulltext(jobId: id, bookTitle: "Atlas", bookAuthor: "Author", chapters: [
            .init(index: 1, name: "Plates", sourcePath: "text/plates.xhtml", text: "Plates",
                  speechText: "Plates", html: html, css: nil, charCount: 6, segments: nil,
                  resources: resources)
        ])
    }

    private func dataURI(_ index: Int, size: Int) -> String {
        "data:image/png;base64,\(imageData(index, size: size).base64EncodedString())"
    }

    func testPayloadOf40FourMebibyteImagesContainsNoImageBytes() throws {
        let id = uniqueId()
        defer { LocalFulltextCache.evict(bookId: id) }
        LocalFulltextCache.save(payload(id, images: Self.imageCount), bookId: id)

        let url = try XCTUnwrap(LocalFulltextCache.storageURL(bookId: id))
        let size = try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(size, 1_024 * 1_024, "the payload holds image bytes (\(size) bytes)")

        // A cold read still renders every picture.
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        let restored = try XCTUnwrap(LocalFulltextCache.read(bookId: id))
        let chapter = try XCTUnwrap(restored.chapters.first)
        let html = EpubResourcePresentation.resolveResourceImageSources(
            chapter.html ?? "", resources: chapter.resources ?? [])
        for index in [0, 17, Self.imageCount - 1] {
            XCTAssertTrue(html.contains(dataURI(index, size: Self.imageBytes)), "image \(index) lost")
        }
    }

    func testOldPayloadWithInlineImagesIsReadableAndRewrittenOnFirstColdRead() throws {
        let id = uniqueId()
        defer { LocalFulltextCache.evict(bookId: id) }
        let size = 256 * 1_024
        let url = try XCTUnwrap(LocalFulltextCache.storageURL(bookId: id))
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        // Mark the heading-contents checks done so the read is not rejected as stale for another reason.
        var old = payload(id, images: 3, size: size)
        old.headingContentsChecked = true
        old.splitContentsChecked = true
        old.unplacedRowsChecked = true
        try encoder.encode(old).write(to: url)
        let oldSize = try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertGreaterThan(oldSize, 3 * size, "fixture must be an old inline payload")

        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        let restored = try XCTUnwrap(LocalFulltextCache.read(bookId: id))
        let chapter = try XCTUnwrap(restored.chapters.first)
        let html = EpubResourcePresentation.resolveResourceImageSources(
            chapter.html ?? "", resources: chapter.resources ?? [])
        for index in 0..<3 { XCTAssertTrue(html.contains(dataURI(index, size: size))) }

        // A URL caches resource values, so ask the file system again.
        let newSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertLessThan(newSize, size, "the old payload was not rewritten without its image bytes")

        // The rewritten payload survives a second cold read.
        LocalFulltextCache.evictInMemoryPayload(bookId: id)
        let again = try XCTUnwrap(LocalFulltextCache.read(bookId: id))
        let second = EpubResourcePresentation.resolveResourceImageSources(
            again.chapters[0].html ?? "", resources: again.chapters[0].resources ?? [])
        for index in 0..<3 { XCTAssertTrue(second.contains(dataURI(index, size: size))) }
    }
}
