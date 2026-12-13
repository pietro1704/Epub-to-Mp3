import XCTest
@testable import EpubToMp3

/// The library's "Recently read or played" order and read dates, which converter-core decides.
final class LibraryRecencyTests: XCTestCase {

    /// LIB-READ-TODAY (Pietro 2026-12-06): adding a book that is already in the library moves it first, but it
    /// was not read, so it must not get an open or play date (the card said "Read today").
    func testReimportingANeverOpenedBookBumpsOnlyItsAddedDate() throws {
        let store = try libraryStore()
        let first = try fixture("first")
        let second = try fixture("second")
        let added = try store.importBook(from: first)
        let other = try store.importBook(from: second)

        let again = try store.importBook(from: first)

        XCTAssertEqual(again.id, added.id)
        XCTAssertNil(again.lastOpenedAt, "Adding again is not opening")
        XCTAssertNil(again.lastPlayedAt)
        XCTAssertGreaterThan(again.addedAt, other.addedAt, "Adding again bumps the added date")
        XCTAssertGreaterThan(again.addedAt, added.addedAt)
    }

    /// With the real converter-ffi: the re-added book comes first and its card says Added, never Read.
    func testAReaddedNeverOpenedBookComesFirstWithoutAReadDate() throws {
        let store = try libraryStore()
        let file = try fixture("added")
        let added = try store.importBook(from: file)
        let opened = try store.importBook(from: try fixture("opened"))
        _ = try store.openBookFile(id: opened.id)

        let again = try store.importBook(from: file)

        XCTAssertEqual(LibraryGridModel(books: store.books).arrangedBooks().map(\.id), [added.id, opened.id])
        let recency = LibraryRecency(books: store.books)
        XCTAssertNil(recency.lastReadAt(added.id))
        XCTAssertNotNil(recency.lastReadAt(opened.id), "Opening is a read")
        let facts = LibraryBookFacts(book: again)
        XCTAssertNil(facts.lastReadAt, "The card says Added, never Read today")
        XCTAssertEqual(facts.addedAt, again.addedAt)
    }

    /// DEVICE-PASS macOS (2026-12-13): opening "Book language" or the converter on a never opened book made
    /// its card say "Read today".
    @MainActor
    func testInspectingABookFileIsNotReadingIt() async throws {
        let store = try libraryStore()
        let inspected = try store.importBook(from: try EpubFixture.createWithChapter(body: "Language \(UUID())"))
        let converted = try store.importBook(from: try EpubFixture.createWithChapter(body: "Convert \(UUID())"))
        ReaderModelSwitch.resetCachesForTesting()

        _ = await ReaderModelSwitch.analysis(of: inspected, library: store)
        #if os(macOS)
        let settingsSuite = "library.recency.settings.\(UUID().uuidString)"
        let settings = try AppSettings(defaults: XCTUnwrap(UserDefaults(suiteName: settingsSuite)))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: settingsSuite) }
        let controller = MacConvertScreenController(settings: settings, library: store)
        await controller.selectLibraryBook(converted.id, startImmediately: false)
        XCTAssertEqual(controller.selectedBookID, converted.id)
        #endif

        XCTAssertEqual(store.books.compactMap(\.lastOpenedAt), [])
    }

    /// Without the converter library the books keep the given order and none has a read date.
    func testWithoutTheConverterTheGivenOrderStays() {
        struct Unavailable: Error {}
        let books = [BookEntity.recencyFixture("a", addedAt: 1, openedAt: 9), .recencyFixture("b", addedAt: 5)]
        let model = LibraryGridModel(books: books, recentOrder: { _ in throw Unavailable() })
        XCTAssertEqual(model.arrangedBooks().map(\.id), ["a", "b"])
        XCTAssertNil(LibraryBookFacts(book: books[0], recentOrder: { _ in throw Unavailable() }).lastReadAt)
    }

    /// The shared contract case through the real converter-ffi, as the library sends it.
    func testTheLibrarySendsConverterCoreItsContractCase() {
        let books = [BookEntity.recencyFixture("read", addedAt: 100_000, openedAt: 500_000),
                     .recencyFixture("played", addedAt: 200_000, playedAt: 700_000),
                     .recencyFixture("readded", addedAt: 900_000)]
        let recency = LibraryRecency(books: books)
        XCTAssertEqual(recency.order(books).map(\.id), ["readded", "played", "read"])
        XCTAssertEqual(recency.lastReadAt("played"), Date(timeIntervalSince1970: 700))
        XCTAssertNil(recency.lastReadAt("readded"))
    }

    private func libraryStore() throws -> LibraryStore {
        let suite = "library.recency.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = LibraryStore(defaults: defaults, defaultsKey: "library.books.v1")
        addTeardownBlock {
            try? store.flushPersistenceSync()
            defaults.removePersistentDomain(forName: suite)
        }
        return store
    }

    private func fixture(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("library-recency-\(name)-\(UUID().uuidString).epub")
        try Data("library-recency-\(name)".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

private extension BookEntity {
    /// A book whose times are milliseconds since the Unix epoch.
    static func recencyFixture(_ id: String, addedAt: Double, openedAt: Double? = nil,
                               playedAt: Double? = nil) -> BookEntity {
        func date(_ millis: Double) -> Date { Date(timeIntervalSince1970: millis / 1000) }
        return BookEntity(id: id, title: id, bookmark: Data([1]), displayFilename: "\(id).epub",
                          addedAt: date(addedAt), lastOpenedAt: openedAt.map(date), lastPlayedAt: playedAt.map(date))
    }
}
