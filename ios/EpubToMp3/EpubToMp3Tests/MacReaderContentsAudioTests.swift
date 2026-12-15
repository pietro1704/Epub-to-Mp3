#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// PARITY-MAC-READER-5: the Mac contents list offers the iPhone's chapter audio controls: a download
/// button per chapter and the download all, cancel and remove actions.
@MainActor
final class MacReaderContentsAudioTests: XCTestCase {
    /// The row state comes from the embedded Rust library.
    func testAFailedChapterOffersARetry() {
        let row = MacChapterAudioRowState(isDownloaded: false, artifact: .failed, hasDownloads: true, isChapterRow: true)
        XCTAssertEqual(row.symbol, "arrow.clockwise.circle")
        XCTAssertTrue(row.isButtonEnabled)
    }

    func testContentsOffersTheiPhoneChapterAudioControls() async throws {
        let suite = "mac-contents-audio-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let source = try EpubFixture.createWithChapters(["First synthetic chapter.", "Second synthetic chapter."])
        let library = LibraryStore(defaults: defaults, importDirectory: root)
        let book = try library.importBook(from: source)
        let keys = [ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey,
                    AudioPlayer.readerCurrentSentenceIdDefaultsKey]
        let previous = keys.map { UserDefaults.standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: .standard)
        let controller = MacReaderViewController(library: library, settings: AppSettings(defaults: defaults),
            player: player, bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            onClose: {})
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil); window.contentViewController = nil; window.close()
            player.stop()
            for (key, value) in zip(keys, previous) { UserDefaults.standard.set(value, forKey: key) }
            ReaderProgressStore.evict(bookId: book.id)
            LocalFulltextCache.evict(bookId: book.id)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: root)
        }
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 650))
        window.makeKeyAndOrderFront(nil)
        controller.setBook(book.id)
        let textView = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? MacReaderTextView }.first)
        for _ in 0..<50 where textView.string.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let contents = try XCTUnwrap(MacReaderToolControl.find(.contents, in: controller.view))
        XCTAssertTrue(contents.send())
        func contentsList() -> NSTableView? {
            NSApp.windows.lazy.compactMap { candidate in
            candidate.contentView.flatMap { content in
                self.descendants(content).compactMap { $0 as? NSTableView }
                    .first { $0.delegate is MacReaderContentsPresentation }
            }
        }.first
        }
        try await pollUntil { contentsList() != nil }

        let list = try XCTUnwrap(contentsList())
        list.layoutSubtreeIfNeeded()
        for row in 0..<list.numberOfRows { _ = list.view(atColumn: 0, row: row, makeIfNecessary: true) }
        let popover = try XCTUnwrap(list.window?.contentView)
        let present = Set(descendants(popover).map { $0.accessibilityIdentifier() })
        let expected = ["reader.toc.actions", "reader.toc.download.0", "reader.toc.download.1"]
        XCTAssertEqual(expected.filter { !present.contains($0) }, [], "missing contents audio controls")
    }

    /// The Mac has no Files copy of a download, so the kept download itself must show and be removable.
    func testAKeptDownloadShowsAsDownloadedAndCanBeRemovedWithoutAFilesCopy() async throws {
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter("Synthetic text.")])
        harness.installTeardown(in: self)
        let bookID = harness.book.id
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(bookID, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? await LocalAudioArtifactStore.shared.removeAllAudio(bookID: bookID)
            try? FileManager.default.removeItem(at: root)
        }
        let audio = root.appendingPathComponent("chapter.mp3")
        try Data(repeating: 7, count: 64).write(to: audio)
        _ = try await LocalAudioArtifactStore.shared.retainDownload(from: audio, request: .init(
            bookID: bookID, bookTitle: "Synthetic", author: nil,
            chapterIndex: 0, chapterTitle: "Chapter", textOffset: 0))
        let downloads = ReaderChapterDownloads(book: harness.book,
            library: LibraryStore(defaults: harness.defaults, importDirectory: root),
            settings: harness.settings, snapshot: nil)
        let contents = MacReaderContentsPresentation(document: harness.document, composition: harness.composition,
            persistProgress: {}, showChapter: { _ in }, makeDownloads: { downloads })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { harness.composition.tocPopover.performClose(nil); window.orderOut(nil); window.close() }
        let anchor = NSButton(frame: NSRect(x: 10, y: 10, width: 40, height: 20))
        try XCTUnwrap(window.contentView).addSubview(anchor)
        window.makeKeyAndOrderFront(nil)
        contents.showTOC(anchor)
        func spoken() -> String? {
            contents.tableView(harness.composition.chaptersTable, viewFor: nil, row: 0)
                .flatMap { cell in descendants(cell).first { $0.accessibilityIdentifier() == "reader.toc.download.0" } }?
                .accessibilityLabel()
        }
        for _ in 0..<30 where spoken() != L10n.string("toc.removeDownload") {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(spoken(), L10n.string("toc.removeDownload"))

        await downloads.remove(chapter: 0)
        let kept = try await LocalAudioArtifactStore.shared.downloadedChapterIndices(bookID: bookID)
        XCTAssertEqual(kept, [], "Removing the download must release the kept audio")
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
#endif
