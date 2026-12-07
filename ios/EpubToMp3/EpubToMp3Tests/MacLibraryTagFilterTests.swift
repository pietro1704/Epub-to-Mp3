#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MAC-16E-PARITY-AUDIT: the iPhone 16e Library menu filters the grid by tag with an
/// "All Books" choice; the macOS Library menu offers the same.
@MainActor
final class MacLibraryTagFilterTests: XCTestCase {
    func testMoreMenuFiltersTheGridByTagLikeTheIPhone() throws {
        let suite = "MacLibraryTagFilter.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let books = [("a", ["History"]), ("b", ["Fiction"]), ("c", [])].map { id, tags in
            BookEntity(id: id, title: "Book \(id)", bookmark: Data([1]), displayFilename: "\(id).epub",
                       addedAt: .now, tags: tags)
        }
        defaults.set(try JSONEncoder().encode(books), forKey: "library.books.v1")
        let library = LibraryStore(defaults: defaults)
        XCTAssertEqual(library.books.count, 3)
        let controller = MacLibraryViewController(library: library,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            onOpenBook: { _ in }, onDownloadBook: { _ in }, onConvertBook: { _ in })
        controller.loadViewIfNeeded()

        let menu = controller.makeMoreMenu()
        let titles = menu.items.map(\.title)
        for expected in [L10n.string("library.allBooks"), "Fiction", "History"] {
            XCTAssertTrue(titles.contains(expected), "Library menu is missing \(expected): \(titles)")
        }
        let history = try XCTUnwrap(menu.items.first { $0.title == "History" })
        _ = history.target?.perform(history.action, with: history)
        XCTAssertEqual(controller.arrangedBookIDs, ["a"])
        let all = try XCTUnwrap(controller.makeMoreMenu().items.first { $0.title == L10n.string("library.allBooks") })
        _ = all.target?.perform(all.action, with: all)
        XCTAssertEqual(Set(controller.arrangedBookIDs), ["a", "b", "c"])
    }
}
#endif
