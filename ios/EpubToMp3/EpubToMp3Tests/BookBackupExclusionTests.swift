import XCTest
#if os(macOS)
import AppKit
#endif
@testable import EpubToMp3

/// Only books, positions and settings are backed up: a book can opt out of the iCloud backup, and generated
/// audio and speech models never enter it. converter-core owns what is stored (SharedContractsTests binds it).
final class BookBackupExclusionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func book() -> BookEntity {
        BookEntity(id: "a", title: "A", bookmark: Data([1]), displayFilename: "a.epub", addedAt: Date(timeIntervalSince1970: 1))
    }

    func testChoosingToExcludeAFileKeepsItOutOfTheBackupAndStoresTheCoreMetadata() throws {
        let file = root.appendingPathComponent("a.epub")
        try Data([1, 2, 3]).write(to: file)
        let policy = BookBackupExclusion()

        let excluded = try policy.apply(true, to: book(), file: file)
        XCTAssertEqual(excluded.excludedFromBackup, true)
        XCTAssertTrue(BookBackupExclusion.isExcluded(file))

        let included = try policy.apply(false, to: excluded, file: file)
        XCTAssertNil(included.excludedFromBackup, "A book included in the backup carries no flag.")
        XCTAssertFalse(BookBackupExclusion.isExcluded(file))
    }

    func testHeavyFoldersAreExcludedFromTheBackup() throws {
        let audio = root.appendingPathComponent("LocalAudioArtifacts", isDirectory: true)
        let models = root.appendingPathComponent("TTSModels", isDirectory: true)
        try BookBackupExclusion.excludeHeavyStorage([audio, models])
        XCTAssertTrue(BookBackupExclusion.isExcluded(audio))
        XCTAssertTrue(BookBackupExclusion.isExcluded(models))
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().map(\.lastPathComponent).contains("LocalAudioArtifacts"))
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().map(\.lastPathComponent).contains("TTSModels"))
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().map(\.lastPathComponent).contains("RustConversions"),
                      "Converted MP3s are generated audio and must stay out of the backup.")
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().contains(AudiobookDownloadStorage.audiobooksRootLocation()),
                      "Offline chapters are generated audio and must stay out of the backup.")
    }

    @MainActor
    func testTheLibraryActionTogglesTheBookAndKeepsTheChoice() throws {
        let file = root.appendingPathComponent("a.epub")
        try Data([1]).write(to: file)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(try JSONEncoder().encode([book()]), forKey: "library.books.v1")
        let library = LibraryStore(defaults: defaults)

        try library.setBackupExcluded(true, of: "a", file: file)
        XCTAssertEqual(library.books.first?.excludedFromBackup, true)
        XCTAssertTrue(BookBackupExclusion.isExcluded(file))
        try library.flushPersistenceSync()
        XCTAssertEqual(LibraryStore(defaults: defaults).books.first?.excludedFromBackup, true, "The choice survives a relaunch.")

        try library.setBackupExcluded(false, of: "a", file: file)
        XCTAssertNil(library.books.first?.excludedFromBackup)
        XCTAssertFalse(BookBackupExclusion.isExcluded(file))
    }

#if os(macOS)
    @MainActor
    func testTheMacLibraryMenuTogglesTheBookBackup() throws {
        let file = root.appendingPathComponent("a.epub")
        try Data([1]).write(to: file)
        var entry = book()
        entry = BookEntity(id: entry.id, title: entry.title,
                           bookmark: try LibraryBookmarkAccess.makeBookmark(for: file),
                           displayFilename: entry.displayFilename, addedAt: entry.addedAt)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(try JSONEncoder().encode([entry]), forKey: "library.books.v1")
        let library = LibraryStore(defaults: defaults)
        let controller = MacLibraryViewController(library: library, bookmarkStore: BookmarkStore(defaults: defaults),
            onOpenBook: { _ in }, onDownloadBook: { _ in }, onConvertBook: { _ in },
            confirmRemoval: { _, _ in false })
        _ = controller.view

        for (key, excluded) in [("library.excludeFromBackup", true), ("library.includeInBackup", false)] {
            // The grid reloads from the library on the next main run loop turn.
            var found: NSMenuItem?
            for _ in 0..<100 where found == nil {
                found = controller.collectionView(NSCollectionView(), menuForItemsAt: [IndexPath(item: 0, section: 0)])?
                    .items.first { $0.title == L10n.string(key) }
                if found == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            }
            let item = try XCTUnwrap(found, key)
            NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
            XCTAssertEqual(library.books.first?.excludedFromBackup == true, excluded)
            XCTAssertEqual(BookBackupExclusion.isExcluded(file), excluded)
        }
    }
#endif

    func testTheMenuItemTitleFollowsTheStateInEveryLanguage() throws {
        XCTAssertEqual(BookBackupExclusion.menuTitleKey(isExcluded: false), "library.excludeFromBackup")
        XCTAssertEqual(BookBackupExclusion.menuTitleKey(isExcluded: true), "library.includeInBackup")
        let expected = ["pt-BR": "Não incluir no backup do iCloud", "en": "Don't include in iCloud backup",
                        "es": "No incluir en la copia de seguridad de iCloud"]
        for (language, title) in expected {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings",
                                                     inDirectory: nil, forLocalization: language))
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
            XCTAssertEqual(table["library.excludeFromBackup"], title, language)
            XCTAssertNotNil(table["library.includeInBackup"], language)
            XCTAssertNotEqual(table["library.includeInBackup"], table["library.excludeFromBackup"], language)
        }
    }
}
