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
