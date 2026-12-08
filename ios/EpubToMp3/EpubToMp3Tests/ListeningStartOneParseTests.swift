import XCTest
@testable import EpubToMp3

/// Audit P-02: one listening start reads the book once. The Rust side shares one parse per session
/// (#2271); the Apple side must open one session and hash the source once for the whole start.
@MainActor
final class ListeningStartOneParseTests: XCTestCase {
    func testAListeningStartOpensOneSessionAndHashesTheSourceOnce() async throws {
        let page = { (head: String, body: String) in
            "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(head)</title></head><body>\(body)</body></html>"
        }
        let source = try EpubFixture.createWithNavigation(documents: [
            (path: "one.xhtml", html: page("One", "<h1>One</h1><p>The first synthetic chapter has words.</p>")),
            (path: "two.xhtml", html: page("Two", "<h1>Two</h1><p>The second synthetic chapter has words.</p>"))
        ])
        let missingModels = FileManager.default.temporaryDirectory
            .appendingPathComponent("one-parse-missing-models-\(UUID().uuidString)")
        defer { for url in [source, missingModels] { try? FileManager.default.removeItem(at: url) } }
        var options = ConversionOptions()
        options.language = "en"
        options.modelsRoot = missingModels.path
        let control = try RustConversionCoordinator.makePlaybackControl()
        // A book that is open in the reader has its text cached; without it the start would parse the book
        // once more for the reader's own text, which is not part of the start being measured.
        let sourceID = try BookContentIdentity.hash(of: source)
        LocalFulltextCache.save(EpubFallbackParser.parse(url: source, bookId: sourceID), bookId: sourceID)
        let opensBefore = ConverterFFIAdapter.sessionOpens.count(for: source)
        let hashesBefore = BookContentIdentity.computeCount(for: source)

        // A bounded request makes the coordinator resolve its chapter range, the case that used to parse again.
        // Conversion itself may fail on the missing models: the opens being counted happen before that.
        _ = try? await RustConversionCoordinator.executeStreaming(
            bookURL: source, jobID: UUID().uuidString, chapterStart: 0, chapterEnd: 0, control: control,
            options: options, onProgress: { _ in control.cancel() }, onChapterCompleted: nil, onAudioChunk: nil)

        XCTAssertEqual(ConverterFFIAdapter.sessionOpens.count(for: source) - opensBefore, 1,
                       "One listening start must parse the book once")
        XCTAssertEqual(BookContentIdentity.computeCount(for: source) - hashesBefore, 1,
                       "One listening start must hash the source once")
    }

    func testSourceIdentityIsHashedAgainOnlyWhenTheFileChanges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("identity-\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("first".utf8).write(to: file)
        let cache = SourceIdentityCache()

        let first = try cache.hash(of: file)
        XCTAssertEqual(try cache.hash(of: file), first)
        XCTAssertEqual(BookContentIdentity.computeCount(for: file), 1, "An unchanged file is hashed once")

        try Data("second, longer".utf8).write(to: file)
        XCTAssertNotEqual(try cache.hash(of: file), first, "An edited file gets its new identity")
        XCTAssertEqual(BookContentIdentity.computeCount(for: file), 2)
    }
}
