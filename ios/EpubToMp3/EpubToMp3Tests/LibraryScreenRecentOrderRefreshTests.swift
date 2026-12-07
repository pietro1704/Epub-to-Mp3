#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// The Library shows converter-core's "Recently read or played" order whenever it changes or
/// the app becomes active, not only when the screen appears.
@MainActor
final class LibraryScreenRecentOrderRefreshTests: XCTestCase {
    private func makeScreen() throws -> (LibraryScreenController, LibraryStore, UIWindow, LibraryGridController, () -> Void) {
        let suite = "library-recent-refresh-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let first = BookEntity(id: "first", title: "First Synthetic", bookmark: Data([1]),
                               displayFilename: "first.epub", addedAt: Date(timeIntervalSince1970: 2_000))
        let second = BookEntity(id: "second", title: "Second Synthetic", bookmark: Data([2]),
                                displayFilename: "second.epub", addedAt: Date(timeIntervalSince1970: 1_000))
        defaults.set(try JSONEncoder().encode([first, second]), forKey: "library.books.v1")
        LibraryGridModel.SortMode.lastPlayed.save(in: defaults)
        let library = LibraryStore(defaults: defaults)
        let controller = LibraryScreenController(
            library: library, settings: AppSettings(defaults: defaults),
            player: AudioPlayer(), playerPresentation: PlayerPresentation(defaults: defaults),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.children.compactMap { $0 as? LibraryGridController }.first)
        grid.collectionView.layoutIfNeeded()
        return (controller, library, window, grid, {
            window.isHidden = true
            window.rootViewController = nil
            defaults.removePersistentDomain(forName: suite)
        })
    }

    private func firstTileLabel(_ grid: LibraryGridController) -> String? {
        grid.collectionView.layoutIfNeeded()
        return grid.collectionView.cellForItem(at: IndexPath(item: 0, section: 0))?.accessibilityLabel
    }

    private func settle() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    func testListeningToABookMovesItFirstWhileTheLibraryIsAlreadyShown() async throws {
        let (_, library, _, grid, close) = try makeScreen()
        defer { close() }
        XCTAssertEqual(firstTileLabel(grid), "First Synthetic")
        library.recordPlayback(of: "second")
        await settle()
        XCTAssertEqual(firstTileLabel(grid), "Second Synthetic")
    }
}
#endif
