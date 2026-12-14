#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

@MainActor
final class MacMiniPlayerBookRemovalTests: XCTestCase {
    func testRemovingThePlayingBookRemovesItFromTheMiniPlayer() async throws {
        let suite = "MiniRemoval.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let input = try EpubFixture.createWithChapter(body: "A local removal fixture. \(suite)", includeCover: false)
        let book = try library.importBook(from: input)
        let standard = UserDefaults.standard
        let keys = [ReaderSessionState.currentlyReadingBookIDKey, AudioPlayer.currentBookIDDefaultsKey,
                    "readerWarmBookIDs.v1"]
        let saved = keys.map { standard.object(forKey: $0) }
        keys.forEach { standard.removeObject(forKey: $0) }
        standard.set(book.id, forKey: AudioPlayer.currentBookIDDefaultsKey)
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: .standard)
        let root = MacAppKitRootController(settings: AppSettings(defaults: defaults), library: library,
            player: player, bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            playerPresentation: PlayerPresentation(defaults: defaults))
        let window = NSWindow(contentViewController: root)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 650))
        defer {
            window.contentViewController = nil
            window.close()
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            for url in [directory, input] { try? FileManager.default.removeItem(at: url) }
        }
        window.layoutIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let detail = root.splitViewItems[1].viewController.view
        let dismiss = try XCTUnwrap(descendants(detail).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "miniPlayer.dismiss" })
        XCTAssertFalse(dismiss.isHiddenOrHasHiddenAncestor)

        library.remove(id: book.id)
        try await pollUntil { dismiss.isHiddenOrHasHiddenAncestor }

        XCTAssertTrue(dismiss.isHiddenOrHasHiddenAncestor, "The mini player must not keep a removed book")
    }
}
#endif
