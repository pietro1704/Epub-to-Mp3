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

/// A listener who goes back during a streaming job gets a chapter outside the requested range.
/// The finished job must still be accepted, with that chapter in its book position.
@MainActor
final class ListeningEarlierChapterResultTests: XCTestCase {
    func testAStreamingJobWithAnEarlierChapterFinishesWithTheChaptersInBookOrder() async throws {
        let page = { (name: String) in
            (path: "\(name).xhtml", html: "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(name)</title></head>"
                + "<body><h1>\(name)</h1><p>This synthetic chapter \(name) has a few words.</p></body></html>")
        }
        let source = try EpubFixture.createWithNavigation(documents: [page("One"), page("Two"), page("Three")])
        defer { try? FileManager.default.removeItem(at: source) }
        let suite = "earlier-chapter-\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: root) }
        var options = ConversionOptions.selectedEngine("system")
        options.language = "en"
        let output = RustConversionOutputStore(root: root, notificationCenter: NotificationCenter())
        let control = try RustConversionCoordinator.makePlaybackControl()

        let result = try await RustConversionCoordinator(outputStore: output).convert(
            bookURL: source, jobID: UUID().uuidString, chapterStart: 1, chapterEnd: -1,
            options: options, playbackControl: control,
            onProgress: { _ in control.prioritize(chapterIndex: 0) })

        XCTAssertEqual(try result.snapshot().playableChapters.map(\.index), [0, 1, 2])
    }
}

/// WHOLE-BOOK-RECONVERTS-CONVERTED-CHAPTER: a chapter converted from the Convert tab is not synthesized again.
@MainActor
final class BookDownloadReusesConvertedChapterTests: XCTestCase {
    func testDownloadingAChapterConvertedFromTheConvertTabDoesNotConvertItAgain() async throws {
        let suite = "download-reuse-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let fixture = try EpubFixture.createWithChapters(
            ["First chapter words.", "Second chapter words.", "Third chapter words."])
        let library = LibraryStore(defaults: defaults, importDirectory: directory)
        let book = try library.importBook(from: fixture)
        let bookID = book.id
        addTeardownBlock {
            try? await LocalAudioArtifactStore.shared.removeAllAudio(bookID: bookID)
            try? await RustConversionOutputStore.shared.removeAudio(bookID: bookID)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: fixture)
            try? FileManager.default.removeItem(at: directory)
        }
        var options = ConversionOptions.selectedEngine("system")
        options.language = "en"
        let file = try await library.openBookFileAsync(id: bookID)
        _ = try await RustConversionCoordinator.execute(
            bookURL: file, jobID: UUID().uuidString, chapterStart: 0, chapterEnd: 0, options: options,
            onProgress: nil, onChapterCompleted: nil)
        let before = try await jobs(of: bookID)
        XCTAssertEqual(before, 1)

        let downloads = ReaderChapterDownloads(book: book, library: library,
                                               settings: AppSettings(defaults: defaults), snapshot: nil)
        downloads.start([0])
        for _ in 0..<600 where downloads.isBusy { try await Task.sleep(nanoseconds: 100_000_000) }

        let after = try await jobs(of: bookID)
        XCTAssertEqual(after, before, "The converted chapter was synthesized again")
        let kept = try await LocalAudioArtifactStore.shared.downloadedChapterIndices(bookID: bookID)
        XCTAssertEqual(kept, [0])
    }

    private func jobs(of bookID: String) async throws -> Int {
        var count = 0
        for job in try FileManager.default.contentsOfDirectory(atPath: RustConversionOutputStore.defaultRoot.path) {
            if await RustConversionOutputStore.shared.recordedOwner(ofJob: job)?.bookID == bookID { count += 1 }
        }
        return count
    }
}
