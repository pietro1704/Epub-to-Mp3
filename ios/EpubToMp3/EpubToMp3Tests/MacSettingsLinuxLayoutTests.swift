#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MAC-SETTINGS-TABS-LIKE-LINUX: the macOS Settings screen follows the Linux
/// (Flutter) organization — Models first, then Reader with a Reading
/// preferences page, Playback, Storage, Advanced and About — while the rows
/// keep the iPhone content.
@MainActor
final class MacSettingsLinuxLayoutTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        suite = "MacSettingsLinuxLayout.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        try await super.tearDown()
    }

    func testSectionsFollowTheLinuxOrderWithReadingPreferencesOnTheirOwnPage() throws {
        let settings = AppSettings(defaults: defaults)
        let (controller, window) = host(settings)
        defer { window.close() }

        let titles = ["models.title", "settings.reader", "settings.playback", "settings.storage",
                      "settings.advanced", "settings.about"].map { L10n.string($0) }
        let tops = try titles.map { title -> CGFloat in
            let label = try XCTUnwrap(labels(in: controller.view).first { $0.stringValue == title },
                                      "Missing Settings section \(title)")
            return label.convert(label.bounds, to: nil).maxY
        }
        XCTAssertEqual(tops, tops.sorted(by: >), "Sections must read top to bottom as \(titles)")

        XCTAssertNil(control(in: controller.view, identifier: "settings.font"),
                     "Reader appearance lives on the Reading preferences page, as on Linux")
        let disclosure = try XCTUnwrap(control(in: controller.view,
                                               identifier: "settings.readingPreferences.disclosure") as? NSButton)
        attach(window, name: "mac-settings-linux-layout")
        disclosure.performClick(nil)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(labels(in: controller.view).contains { $0.stringValue == L10n.string("settings.readingPreferences") })
        for identifier in ["settings.fontSize", "settings.font", "settings.theme", "settings.layout"] {
            let view = try XCTUnwrap(control(in: controller.view, identifier: identifier), identifier)
            XCTAssertFalse(view.isHiddenOrHasHiddenAncestor, identifier)
        }
        attach(window, name: "mac-settings-reading-preferences")
        let back = try XCTUnwrap(control(in: controller.view, identifier: "settings.voiceModels.back") as? NSButton)
        back.performClick(nil)
        XCTAssertFalse(disclosure.isHiddenOrHasHiddenAncestor)
    }

    func testManageDownloadsUsesTheSingularForOneDownloadedChapter() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("downloads-singular-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        L10n.bundleOverrideForTesting = try XCTUnwrap(L10n.localizationBundle("pt-BR"))
        defer { L10n.bundleOverrideForTesting = nil }
        let store = LocalAudioArtifactStore(root: root)
        _ = try LocalAudioArtifactFixture.seed(
            root: root, bookID: "book-id", bookTitle: "Book", author: "Author",
            chapters: [.init(index: 0, title: "Chapter", audio: Data(repeating: 0xB2, count: 64))])
        try await store.promote(bookID: "book-id", chapterIndex: 0)
        let controller = MacLocalAudioDownloadsViewController(
            library: LibraryStore(defaults: defaults, defaultsKey: "library"), artifactStore: store,
            retainedRoot: root.appendingPathComponent("retained", isDirectory: true))
        controller.loadViewIfNeeded()
        await controller.refreshDownloadedBooks()

        let texts = labels(in: controller.view).map(\.stringValue)
        XCTAssertTrue(texts.contains { $0.contains("1 capítulo baixado •") }, "\(texts)")
    }

    func testManageDownloadsRemovesABooksAudio() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("downloads-remove-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let retained = root.appendingPathComponent("retained", isDirectory: true)
        let store = LocalAudioArtifactStore(root: root)
        _ = try LocalAudioArtifactFixture.seed(
            root: root, bookID: "book-id", bookTitle: "Book", author: "Author",
            chapters: [.init(index: 0, title: "Chapter", audio: Data(repeating: 0xB2, count: 64))])
        try await store.promote(bookID: "book-id", chapterIndex: 0)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library")
        let storage = BookDownloadStorage(artifacts: store, retainedRoot: retained, downloads: .shared)
        let controller = MacLocalAudioDownloadsViewController(
            library: library, artifactStore: store, retainedRoot: retained)
        controller.loadViewIfNeeded()
        let found = try await storage.entries(books: library.books)
        let entry = try XCTUnwrap(found.first)

        await controller.removeDownloadedAudio(entry)

        let left = try await storage.entries(books: library.books)
        XCTAssertTrue(left.isEmpty)
        let texts = labels(in: controller.view).map(\.stringValue)
        XCTAssertTrue(texts.contains(L10n.string("settings.noDownloadedBooks")), "\(texts)")
    }

    func testReaderAndPlaybackRowsChangeTheSharedSettings() throws {
        let settings = AppSettings(defaults: defaults)
        settings.readerAutoScroll = true
        settings.readerAudioTrackingEnabled = true
        settings.playbackForwardSeconds = 15
        settings.playbackBackwardSeconds = 15
        settings.remoteButtonMode = .chapter
        let (controller, window) = host(settings)
        defer { window.close() }

        let autoScroll = try XCTUnwrap(control(in: controller.view, identifier: "settings.reader.autoScroll") as? NSSwitch)
        XCTAssertEqual(autoScroll.state, .on)
        let trailing = autoScroll.convert(autoScroll.bounds, to: controller.view).maxX
        XCTAssertGreaterThan(trailing, controller.view.bounds.width * 0.75,
                             "Row controls sit at the trailing edge, as on Linux")
        autoScroll.performClick(nil)
        XCTAssertFalse(settings.readerAutoScroll)
        let tracking = try XCTUnwrap(control(in: controller.view, identifier: "settings.reader.audioTracking") as? NSSwitch)
        tracking.performClick(nil)
        XCTAssertFalse(settings.readerAudioTrackingEnabled)

        for (identifier, forward) in [("settings.skipForward", true), ("settings.skipBackward", false)] {
            let popup = try XCTUnwrap(control(in: controller.view, identifier: identifier) as? NSPopUpButton)
            XCTAssertEqual(popup.itemTitles, [15, 30, 45, 60].map { L10n.string("settings.seconds", $0) })
            XCTAssertEqual(popup.titleOfSelectedItem, L10n.string("settings.seconds", 15))
            popup.selectItem(at: 1)
            _ = popup.target?.perform(popup.action, with: popup)
            XCTAssertEqual(forward ? settings.playbackForwardSeconds : settings.playbackBackwardSeconds, 30)
        }

        for (length, choices, selected) in [(PlaybackResumeRewind.Length.micro, [0, 1, 2, 3, 5], 2),
                                            (.short, [0, 5, 10, 15, 30, 60], 10), (.long, [0, 5, 10, 15, 30, 60], 30)] {
            let popup = try XCTUnwrap(control(in: controller.view, identifier: length.titleKey) as? NSPopUpButton)
            XCTAssertEqual(popup.itemTitles, choices.map(PlaybackResumeRewind.label(seconds:)))
            XCTAssertEqual(popup.titleOfSelectedItem, PlaybackResumeRewind.label(seconds: selected))
            popup.selectItem(at: choices.count - 1)
            _ = popup.target?.perform(popup.action, with: popup)
            XCTAssertEqual(settings.resumeRewindSeconds(length), choices.last)
        }

        let remote = try XCTUnwrap(control(in: controller.view, identifier: "settings.remoteButtons") as? NSSegmentedControl)
        XCTAssertEqual((0..<remote.segmentCount).map { remote.label(forSegment: $0) },
                       RemoteButtonMode.allCases.map(\.title))
        XCTAssertEqual(remote.selectedSegment, 0)
        remote.selectedSegment = 1
        _ = remote.target?.perform(remote.action, with: remote)
        XCTAssertEqual(settings.remoteButtonMode, .skip)

        let platform = try XCTUnwrap(control(in: controller.view, identifier: "settings.platform") as? NSTextField)
        XCTAssertEqual(platform.stringValue, "macOS")
    }

    /// PARITY-MAC-SETTINGS-2: as on Linux, from 960 points Models and the preferences
    /// scroll in two side-by-side columns; narrower, they stay in one.
    func testWideSettingsShowModelsAndPreferencesInTwoColumns() throws {
        let (controller, window) = host(AppSettings(defaults: defaults))
        defer { window.close() }

        for (width, columns) in [(CGFloat(1200), true), (900, false), (1100, true)] {
            window.setContentSize(NSSize(width: width, height: 700))
            controller.view.layoutSubtreeIfNeeded()
            // Wide, the left column is the Models screen itself; narrow, Models is a row that opens it.
            let models = try XCTUnwrap(control(in: controller.view,
                                               identifier: columns ? "models.table" : "settings.speechModels.disclosure"))
            let reader = try XCTUnwrap(control(in: controller.view, identifier: "settings.reader.autoScroll"))
            let modelsScroll = try XCTUnwrap(models.enclosingScrollView)
            let readerScroll = try XCTUnwrap(reader.enclosingScrollView)
            XCTAssertEqual(modelsScroll !== readerScroll, columns, "two columns at \(width)")
            if columns {
                let left = modelsScroll.convert(modelsScroll.bounds, to: controller.view)
                let right = readerScroll.convert(readerScroll.bounds, to: controller.view)
                XCTAssertLessThanOrEqual(left.maxX, right.minX, "Models on the left at \(width)")
                XCTAssertEqual(left.width, right.width, accuracy: 2, "equal columns at \(width)")
                XCTAssertEqual(right.maxX, controller.view.bounds.maxX, accuracy: 2)
            }
            XCTAssertEqual(window.contentView?.bounds.width ?? 0, width, accuracy: 1, "layout must not resize the window")
        }
    }

    /// MAC-SETTINGS-MODELS-INLINE (Pietro, 2026-12-10): wide, the left column shows the Models
    /// screen itself instead of one row over an empty half, and a language page opens inside
    /// that column while the preferences stay on screen.
    func testWideSettingsShowTheModelsScreenInTheLeftColumn() throws {
        let (controller, window) = host(AppSettings(defaults: defaults))
        defer { window.close() }
        window.setContentSize(NSSize(width: 1200, height: 800))
        controller.view.layoutSubtreeIfNeeded()

        XCTAssertNil(control(in: controller.view, identifier: "settings.speechModels.disclosure"),
                     "No lone Models row over an empty column")
        let fallback = try XCTUnwrap(control(in: controller.view, identifier: "settings.tts.automaticSystemFallback"),
                                     "The Models options are in the left column without a click")
        let reader = try XCTUnwrap(control(in: controller.view, identifier: "settings.reader.autoScroll"))
        let left = fallback.convert(fallback.bounds, to: controller.view)
        let right = reader.convert(reader.bounds, to: controller.view)
        XCTAssertLessThan(left.maxX, right.minX, "Models on the left, preferences on the right")
        XCTAssertNotNil(control(in: controller.view, identifier: "models.languages"))
        attach(window, name: "mac-settings-models-inline")

        let languages = try XCTUnwrap(control(in: controller.view, identifier: "models.languages") as? NSButton)
        languages.performClick(nil)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(control(in: controller.view, identifier: "settings.reader.autoScroll"),
                        "Opening a Models page keeps the preferences column on the same screen")

        window.setContentSize(NSSize(width: 900, height: 800))
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(control(in: controller.view, identifier: "settings.speechModels.disclosure"),
                        "Narrow, Models is the row that opens its page")
        XCTAssertNil(control(in: controller.view, identifier: "models.table"))
    }

    /// PARITY-MAC-SETTINGS-4: the Reading preferences page carries the same preferences as on Linux.
    func testReadingPreferencesPageEditsTheRemainingPreferences() throws {
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .paginated
        settings.readerFontFamily = .serif
        settings.readerOverrideFontSize = true
        let (controller, window) = host(settings)
        defer { window.close() }
        let disclosure = try XCTUnwrap(control(in: controller.view,
                                               identifier: "settings.readingPreferences.disclosure") as? NSButton)
        disclosure.performClick(nil)
        controller.view.layoutSubtreeIfNeeded()
        func find(_ identifier: String) throws -> NSView {
            try XCTUnwrap(control(in: controller.view, identifier: identifier), "missing \(identifier)")
        }
        func choose(_ identifier: String, _ index: Int) throws {
            let popup = try XCTUnwrap(try find(identifier) as? NSPopUpButton)
            popup.selectItem(at: index)
            popup.sendAction(popup.action, to: popup.target)
        }
        _ = try find("settings.lineSpacing")
        _ = try find("settings.margin")
        try choose("settings.alignment", try XCTUnwrap(ReaderTextAlignment.allCases.firstIndex(of: .left)))
        XCTAssertEqual(settings.readerTextAlignment, .left)
        try choose("settings.pageTurnStyle", try XCTUnwrap(PageTurnStyle.allCases.firstIndex(of: PageTurnStyle.none)))
        XCTAssertEqual(settings.pageTurnStyle, PageTurnStyle.none)
        let numbers = try XCTUnwrap(try find("settings.pageNumbers") as? NSButton)
        let shown = settings.readerShowPageNumbers
        numbers.performClick(nil)
        XCTAssertEqual(settings.readerShowPageNumbers, !shown)
        attach(window, name: "mac-reading-preferences")
        try XCTUnwrap(try find("settings.originalTypography") as? NSButton).performClick(nil)
        XCTAssertFalse(settings.readerOverrideFontFamily)
        XCTAssertFalse(settings.readerOverrideFontSize)
        try choose("settings.layout", try XCTUnwrap(ReaderLayout.allCases.firstIndex(of: .scrolling)))
        // `control` only returns visible views.
        XCTAssertNil(control(in: controller.view, identifier: "settings.pageTurnStyle"), "scrolling has no page turns")
        XCTAssertNil(control(in: controller.view, identifier: "settings.pageNumbers"))
    }

    /// PARITY-MAC-SETTINGS-5: Playback has the audio rate, kept for the next launch, as on Linux.
    func testPlaybackSectionKeepsTheChosenAudioRate() throws {
        let settings = AppSettings(defaults: defaults)
        let (controller, window) = host(settings)
        defer { window.close() }
        let popup = try XCTUnwrap(control(in: controller.view, identifier: "settings.audioRate") as? NSPopUpButton,
                                  "missing audio rate")
        XCTAssertEqual(popup.titleOfSelectedItem, PlaybackRate.x100.label)
        popup.selectItem(withTitle: PlaybackRate.x150.label)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(AppSettings(defaults: defaults).playbackRate, .x150)
        attach(window, name: "mac-settings-audio-rate")
    }

    /// PARITY-MAC-SETTINGS-6: Storage opens the local audio screen, where each book is removed on its own.
    func testStorageOpensTheLocalAudioScreen() throws {
        let (controller, window) = host(AppSettings(defaults: defaults))
        defer { window.close() }
        let disclosure = try XCTUnwrap(control(in: controller.view,
            identifier: "settings.manageDownloads.disclosure") as? NSButton, "missing local audio row")
        disclosure.performClick(nil)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(descendants(controller.view).first { $0.accessibilityIdentifier() == "settings.downloadedBooks" })
        attach(window, name: "mac-local-audio")
    }

    func testLocalAudioScreenListsEachDownloadedBookWithItsOwnRemoveButton() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mac-downloads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifacts = root.appendingPathComponent("artifacts")
        for number in 1...2 {
            try LocalAudioArtifactFixture.seed(root: artifacts, bookID: "offline-\(number)",
                bookTitle: "Synthetic Offline Book \(number)", author: "Test Author", chapters: [
                    .init(index: 0, title: "Chapter", retention: .downloaded, audio: Data(repeating: 1, count: 4096))])
        }
        let screen = MacLocalAudioDownloadsViewController(library: LibraryStore(defaults: defaults),
            artifactStore: LocalAudioArtifactStore(root: artifacts),
            retainedRoot: root.appendingPathComponent("retained"))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = screen
        window.setContentSize(NSSize(width: 900, height: 500))
        window.orderFrontRegardless()
        await screen.refreshDownloadedBooks()
        screen.view.layoutSubtreeIfNeeded()
        for number in 1...2 {
            XCTAssertNotNil(control(in: screen.view, identifier: "settings.downloadedBook.remove.offline-\(number)"))
        }
        attach(window, name: "mac-local-audio-items")
    }

    private func host(_ settings: AppSettings) -> (MacSettingsViewController, NSWindow) {
        let controller = MacSettingsViewController(settings: settings, library: LibraryStore(defaults: defaults))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 1400),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1400))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    private func labels(in view: NSView) -> [NSTextField] {
        descendants(view).compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor }
    }

    private func control(in view: NSView, identifier: String) -> NSView? {
        descendants(view).first { $0.accessibilityIdentifier() == identifier && !$0.isHiddenOrHasHiddenAncestor }
    }

    private func attach(_ window: NSWindow, name: String) {
        guard let content = window.contentView,
              let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            return XCTFail("Cannot capture the Settings window")
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
