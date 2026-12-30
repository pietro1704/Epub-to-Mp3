import XCTest
@testable import EpubToMp3

/// The cover the user picks wins everywhere and nothing changes before it is confirmed.
@MainActor
final class ChangeCoverTests: XCTestCase {
    private let suite = "change-cover-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func store() throws -> LibraryStore {
        let book = BookEntity(id: "a", title: "Kenobi_z_library", bookmark: Data([1]),
                              displayFilename: "kenobi.epub", addedAt: Date(timeIntervalSince1970: 0),
                              coverPNG: Data([1, 2, 3]))
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        return LibraryStore(defaults: defaults, defaultsKey: "library")
    }

    /// Answers as Rust would: only the iTunes source finds a cover, Open Library is offline.
    nonisolated private func fakeWork(_ lane: CoverLane, _ body: Data, _ completion: @escaping @MainActor (Data?) -> Void) {
        let request = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let apple: [String: Any] = ["id": "apple", "source": "itunes", "title": "Kenobi", "author": "J",
                                    "thumbnail": "https://a.mzstatic.com/s", "image": "https://a.mzstatic.com/l"]
        var reply: [String: Any] = ["error": NSNull()]
        switch request["action"] as? String {
        case "plan":
            reply["query"] = "Kenobi"
            reply["sources"] = ["book", "itunes", "openLibrary"]
        case "search":
            reply["candidates"] = request["source"] as? String == "itunes" ? [apple] : []
            if request["source"] as? String == "openLibrary" { reply["error"] = "offline" }
        case "rank":
            let candidates = request["candidates"] as? [[String: Any]] ?? []
            reply["candidates"] = candidates
            reply["recommended"] = candidates.first?["id"] ?? NSNull()
            reply["selected"] = request["picked"] ?? reply["recommended"]
        default: reply["imageBase64"] = Data([9, 9]).base64EncodedString()
        }
        let data = try? JSONSerialization.data(withJSONObject: reply)
        MainActor.assumeIsolated { completion(data) }
    }

    func testTheRecommendedCoverIsSelectedAndAppliedOnlyOnConfirmation() throws {
        let library = try store()
        let model = CoverChooserModel(bookID: "a", library: library, work: fakeWork)
        var finished = false
        model.onFinish = { finished = true }
        model.start()

        XCTAssertEqual(model.query, "Kenobi")
        XCTAssertEqual(model.selectedID, "apple")
        XCTAssertEqual(model.recommendedID, "apple")
        XCTAssertEqual(model.thumbnails["apple"], Data([9, 9]))
        XCTAssertEqual(model.messageKey, "cover.offline")
        XCTAssertNil(library.books[0].chosenCover)

        model.apply()
        XCTAssertTrue(finished)
        XCTAssertEqual(library.books[0].displayCoverPNG, Data([9, 9]))
        XCTAssertEqual(library.books[0].coverPNG, Data([1, 2, 3]), "The book's own cover is kept")
    }

    func testAChosenCoverSurvivesRefreshesReachesTheWidgetAndCanBeRestored() throws {
        let library = try store()
        let originalKey = library.books[0].coverCacheKey
        library.setChosenCover(Data([9]), of: "a")
        var refreshed = library.books[0]
        refreshed.coverPNG = Data([4])
        library.update(refreshed)

        let saved = try JSONEncoder().encode(library.books)
        XCTAssertEqual(try JSONDecoder().decode([BookEntity].self, from: saved)[0].displayCoverPNG, Data([9]))
        XCTAssertEqual(try JSONDecoder().decode([WidgetBook].self, from: saved)[0].coverPNG, Data([9]))
        XCTAssertNotEqual(library.books[0].coverCacheKey, originalKey)

        CoverChooserModel(bookID: "a", library: library, work: fakeWork).restoreOriginal()
        XCTAssertEqual(library.books[0].displayCoverPNG, Data([4]))
        XCTAssertEqual(library.books[0].coverCacheKey, originalKey)
    }

    func testASourceThatDidNotAnswerIsToldApartFromNoCovers() throws {
        let model = CoverChooserModel(bookID: "a", library: try store()) { _, body, completion in
            let request = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            var reply: [String: Any] = ["candidates": [Any](), "query": "Kenobi",
                                        "sources": ["itunes", "openLibrary"]]
            if request["source"] as? String == "openLibrary" { reply["error"] = "limited" }
            let data = try? JSONSerialization.data(withJSONObject: reply)
            MainActor.assumeIsolated { completion(data) }
        }
        model.start()
        XCTAssertEqual(model.messageKey, "cover.unavailable")
    }

    func testAFailedPlanSearchesNothingAndShowsTheFailure() throws {
        var calls = 0
        let model = CoverChooserModel(bookID: "a", library: try store()) { _, _, completion in
            calls += 1
            MainActor.assumeIsolated { completion(nil) }
        }
        model.start()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(model.messageKey, "cover.unavailable")
    }

    /// Reading a missing cover again must neither replace the chosen one nor bring it back.
    func testReadingStoredCoversAgainKeepsTheChosenCoverAndNeverResurrectsIt() async throws {
        let source = try EpubFixture.createWithNestedCover()
        defer { try? FileManager.default.removeItem(at: source) }
        let saved = BookEntity(id: "nested", title: "Synthetic",
                               bookmark: try LibraryBookmarkAccess.makeBookmark(for: source),
                               displayFilename: "nested.epub", addedAt: Date(timeIntervalSince1970: 0))
        defaults.set(try JSONEncoder().encode([saved]), forKey: "library")
        let library = LibraryStore(defaults: defaults, defaultsKey: "library")
        library.setChosenCover(Data([9]), of: "nested")
        await library.refreshStoredCovers()
        let own = try XCTUnwrap(library.books[0].coverPNG)
        XCTAssertEqual(library.books[0].displayCoverPNG, Data([9]))

        library.setChosenCover(nil, of: "nested")
        await library.refreshStoredCovers()
        XCTAssertNil(library.books[0].chosenCover)
        XCTAssertEqual(library.books[0].displayCoverPNG, own)
        try await library.flushPersistence()
    }

    func testRustPlansTheSearchThroughTheLibrary() throws {
        let request = Data(#"{"action":"plan","title":"Kenobi_z_library"}"#.utf8)
        let reply = try ConverterFFIAdapter().coverSearchJSON(request: request)
        let plan = try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        XCTAssertEqual(plan["query"] as? String, "Kenobi")
    }
}
