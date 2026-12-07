#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// A book's remove sheet comes out of the book it belongs to, not the middle of the screen.
@MainActor
final class LibraryBookAlertAnchorTests: XCTestCase {
    func testRemoveSheetPopoverIsAnchoredToTheTappedBookCell() throws {
        let suite = "library-alert-anchor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Added newest first, so the grid order is alpha, beta, gamma.
        let books = ["alpha", "beta", "gamma"].enumerated().map { index, id in
            BookEntity(id: id, title: "Synthetic \(id)", bookmark: Data([UInt8(index)]),
                       displayFilename: "\(id).epub", addedAt: Date(timeIntervalSince1970: Double(1_000 - index)))
        }
        defaults.set(try JSONEncoder().encode(books), forKey: "library.books.v1")
        LibraryGridModel.SortMode.lastPlayed.save(in: defaults)
        let controller = LibraryScreenController(
            library: LibraryStore(defaults: defaults), settings: AppSettings(defaults: defaults),
            player: AudioPlayer(), playerPresentation: PlayerPresentation(defaults: defaults),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.children.compactMap { $0 as? LibraryGridController }.first)
        grid.collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(grid.collectionView.cellForItem(at: IndexPath(item: 1, section: 0)))
        XCTAssertEqual(cell.accessibilityLabel, "Synthetic beta")

        let source = controller.removeSheetSource(for: books[1])
        XCTAssertTrue(source.view === cell, "the sheet must be anchored to the tapped book cell")
        XCTAssertEqual(source.rect, cell.bounds)
    }
}
#endif
