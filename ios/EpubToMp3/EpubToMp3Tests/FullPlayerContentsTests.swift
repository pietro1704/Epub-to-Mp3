#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

@MainActor
final class FullPlayerContentsTests: XCTestCase {
    func testPlayerOpensReaderContentsWithoutAnAudioSnapshot() async throws {
        let suite = "PlayerReaderContents-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        player.location.bindPlayingBook(suite, chapter: 0)
        let expanded = FullPlayerScreenController(player: player,
            library: LibraryStore(defaults: defaults),
            playerPresentation: PlayerPresentation(defaults: defaults),
            settings: AppSettings(defaults: defaults), onStartListening: {})
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = expanded
        window.makeKeyAndVisible()
        defer {
            expanded.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }

        let requestedSheet = expectation(description: "Reader contents presentation")
        let sheet = UINavigationController(rootViewController: UIViewController())
        expanded.onPresentReaderContents = { bookID, _, present in
            XCTAssertEqual(bookID, suite)
            present(sheet)
            requestedSheet.fulfill()
            return true
        }
        XCTAssertNil(player.snapshot)
        expanded.perform(NSSelectorFromString("tocTapped"))
        await fulfillment(of: [requestedSheet], timeout: 3)
        XCTAssertTrue(expanded.presentedViewController === sheet)
    }

    func testPlayerOnlyContentsKeepsDownloadAvailableForAnUnconvertedChapter() async throws {
        let bookID = "PlayerContents-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: bookID))
        defer { defaults.removePersistentDomain(forName: bookID) }
        let book = BookEntity(id: bookID, title: "Player contents fixture", bookmark: Data([1]),
                              displayFilename: "contents.epub", addedAt: Date())
        let chapters: [EbookFulltext.Chapter] = (1...3).map { index in
            let text = "Chapter \(index)."
            return .init(index: index, name: "Chapter \(index)", text: text,
                         html: nil, css: nil, charCount: text.count, segments: nil)
        }
        let toc: [EbookFulltext.TocEntry] = chapters.map { chapter in
            .init(title: "Authored chapter \(chapter.index)", level: 0,
                  chapterIndex: chapter.index, children: [])
        }
        LocalFulltextCache.save(.init(jobId: bookID, bookTitle: book.title, bookAuthor: nil,
                                     chapters: chapters, toc: toc), bookId: bookID)
        defer { LocalFulltextCache.evict(bookId: bookID) }
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        let library = LibraryStore(defaults: defaults, defaultsKey: "library")
        XCTAssertEqual(library.books.map(\.id), [bookID])

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: UIScreen.main.bounds)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        player.location.bindPlayingBook(bookID, chapter: 0)
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            previousWindow?.makeKey()
        }
        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(bookID).mp3")
        defer { try? FileManager.default.removeItem(at: audioURL) }
        try LegacyAudioImportFixture.audio.write(to: audioURL)
        func makeSnapshot(jobID: String, indices: [Int]) -> JobSnapshot {
            let chapters = indices.map { index in
                JobSnapshot.Chapter(index: index, name: "Chapter \(index + 1)", status: "completed",
                    downloadUrl: audioURL.absoluteString, chars: nil, charsProcessed: nil,
                    progressRatio: 1, durationSeconds: nil, startedAt: nil, completedAt: nil)
            }
            return JobSnapshot(jobId: jobID, state: "finished", bookTitle: nil, bookAuthor: nil,
                coverUrl: nil, coverMimeType: nil, engine: nil, voice: nil, language: nil,
                progressPercent: 100, chaptersTotal: 3, chaptersCompleted: chapters.count,
                chapterProgress: chapters, outputs: nil, logUrl: nil, error: nil,
                lastActivityAt: nil, chapterIndexBase: 0)
        }
        let snapshot = makeSnapshot(jobID: "embedded-\(bookID)", indices: [0])
        player.setSnapshot(snapshot)
        let expanded = FullPlayerScreenController(player: player,
            library: library, playerPresentation: PlayerPresentation(defaults: defaults),
            settings: AppSettings(defaults: defaults),
            onStartListening: { XCTFail("Unconverted chapter must keep a Download action") })
        window.rootViewController = expanded
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        expanded.perform(NSSelectorFromString("tocTapped"))
        for _ in 0..<250 {
            try await Task.sleep(nanoseconds: 20_000_000)
            if expanded.presentedViewController != nil { break }
        }
        let sheet = try XCTUnwrap(expanded.presentedViewController)
        let contents = try contentsController(in: sheet)
        XCTAssertEqual(contents.tableView.numberOfRows(inSection: 0), 3)
        let unconverted = IndexPath(row: 2, section: 0)
        let row = contents.tableView(contents.tableView, cellForRowAt: unconverted)
        XCTAssertEqual(row.accessibilityLabel, "Authored chapter 3")
        XCTAssertEqual(row.selectionStyle, .none)
        XCTAssertNil(contents.tableView(contents.tableView, willSelectRowAt: unconverted))
        XCTAssertEqual(row.accessoryView?.accessibilityLabel, L10n.string("player.downloadChapter"))
        contents.tableView(contents.tableView, didSelectRowAt: unconverted)

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            expanded.presentedViewController == nil
        }, object: nil)
        dismissed.isInverted = true
        await fulfillment(of: [dismissed], timeout: 1.5)
        XCTAssertTrue(expanded.presentedViewController === sheet)
        XCTAssertEqual(player.snapshot?.jobId, snapshot.jobId)
        XCTAssertEqual(player.currentChapterIndex, 0)

        let unrelated = makeSnapshot(jobID: "unrelated-\(bookID)", indices: [2])
        player.setSnapshot(unrelated)
        XCTAssertNil(contents.tableView(contents.tableView, willSelectRowAt: unconverted))
        contents.tableView(contents.tableView, didSelectRowAt: unconverted)
        XCTAssertTrue(expanded.presentedViewController === sheet)
        XCTAssertEqual(player.snapshot?.jobId, unrelated.jobId)
        XCTAssertFalse(player.hasLoadedAudioQueue)
        XCTAssertEqual(contents.tableView.cellForRow(at: unconverted)?.selectionStyle, UITableViewCell.SelectionStyle.none)

        let updated = makeSnapshot(jobID: snapshot.jobId, indices: [0, 2])
        player.setSnapshot(updated)
        for _ in 0..<75 {
            try await Task.sleep(nanoseconds: 20_000_000)
            contents.tableView.layoutIfNeeded()
            if contents.tableView.cellForRow(at: unconverted)?.selectionStyle == .default { break }
        }
        XCTAssertEqual(contents.tableView.cellForRow(at: unconverted)?.selectionStyle, .default,
                       "The open TOC should reflect chapters added to the same job.")
        XCTAssertEqual(contents.tableView(contents.tableView, willSelectRowAt: unconverted), unconverted)
        contents.tableView(contents.tableView, didSelectRowAt: unconverted)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(player.snapshot?.jobId, updated.jobId)
        XCTAssertEqual(player.currentChapterIndex, 1)
        XCTAssertTrue(player.hasLoadedAudioQueue)
    }

    /// IOS-CONTENTS-DOWNLOAD-PROGRESS-PERSIST: when fulltext cache is absent, the full player's
    /// fallback contents list must still include unconverted chapters and run downloads through the
    /// same shared coordinator/store as the reader TOC sheet.
    func testPlayerFallbackContentsWithoutFulltextDownloadsUnconvertedChaptersViaSharedStore() async throws {
        let suite = "PlayerFallbackContents-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let encodedBook = try EpubFixture.createWithChapters(["Chapter one.", "Chapter two.", "Chapter three."])
        let library = LibraryStore(defaults: defaults, importDirectory: directory)
        let book = try library.importBook(from: encodedBook)
        let bookID = book.id
        try library.flushPersistenceSync()
        LocalFulltextCache.evict(bookId: bookID)
        XCTAssertNil(LocalFulltextCache.read(bookId: bookID))

        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(bookID).mp3")
        try LegacyAudioImportFixture.audio.write(to: audioURL)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            LocalFulltextCache.evict(bookId: bookID)
            try? FileManager.default.removeItem(at: audioURL)
            try? FileManager.default.removeItem(at: encodedBook)
            try? FileManager.default.removeItem(at: directory)
        }
        addTeardownBlock {
            try? await LocalAudioArtifactStore.shared.removeAllAudio(bookID: bookID)
        }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: UIScreen.main.bounds)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        player.location.bindPlayingBook(bookID, chapter: 0)
        let settings = AppSettings(defaults: defaults)
        var presentedContents: TocScreenController?
        var readerContents: TocScreenController?
        defer {
            if let readerContents {
                try? triggerMenuAction(L10n.string("chapterList.cancelDownloads"), in: readerContents)
            }
            if let presentedContents {
                try? triggerMenuAction(L10n.string("chapterList.cancelDownloads"), in: presentedContents)
            }
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            previousWindow?.makeKey()
        }

        // Only chapter 0 is converted; chapters 1 and 2 are unconverted (chaptersTotal == 3).
        let convertedChapter = JobSnapshot.Chapter(
            index: 0, name: "Converted Opening", status: "completed",
            downloadUrl: audioURL.absoluteString, chars: nil, charsProcessed: nil,
            progressRatio: 1, durationSeconds: nil, startedAt: nil, completedAt: nil)
        let snapshot = JobSnapshot(
            jobId: "embedded-\(bookID)", state: "finished", bookTitle: book.resolvedTitle,
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: nil, voice: nil,
            language: nil, progressPercent: 33, chaptersTotal: 3, chaptersCompleted: 1,
            chapterProgress: [convertedChapter], outputs: nil, logUrl: nil, error: nil,
            lastActivityAt: nil, chapterIndexBase: 0)
        player.setSnapshot(snapshot)

        let expanded = FullPlayerScreenController(
            player: player, library: library, playerPresentation: PlayerPresentation(defaults: defaults),
            settings: settings, onStartListening: {})
        window.rootViewController = expanded
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        expanded.perform(NSSelectorFromString("tocTapped"))
        for _ in 0..<250 {
            try await Task.sleep(nanoseconds: 20_000_000)
            if expanded.presentedViewController != nil { break }
        }
        let contents = try contentsController(in: expanded.presentedViewController)
        presentedContents = contents

        XCTAssertEqual(
            contents.tableView.numberOfRows(inSection: 0), 3,
            "Fallback full-player contents must list unconverted chapters too")
        if contents.tableView.numberOfRows(inSection: 0) == 3 {
            let unconvertedPath = IndexPath(row: 1, section: 0)
            XCTAssertNil(contents.tableView(contents.tableView, willSelectRowAt: unconvertedPath))
            let row = contents.tableView(contents.tableView, cellForRowAt: unconvertedPath)
            let button = try XCTUnwrap(row.accessoryView as? UIButton)
            XCTAssertEqual(button.accessibilityIdentifier, "reader.toc.download.1")
            XCTAssertTrue(button.isEnabled)
        }

        try triggerMenuAction(L10n.string("player.downloadAll"), in: contents)
        let expectedPrompt = L10n.string("toc.audioPreparingProgress", 1, 3)
        XCTAssertEqual(
            contents.navigationItem.prompt, expectedPrompt,
            "Fallback full-player contents must track Download all via the shared coordinator")

        // Opening a reader contents sheet for the same book must immediately observe the same active download.
        let rows = (0..<3).map { ReaderTocRow(title: "Chapter \($0 + 1)", level: 0, chapterIndex: $0) }
        let readerSheet = ReaderContentsPresentation.makeSheet(
            book: book, rows: rows, library: library, settings: settings,
            snapshot: snapshot, playingIndex: 0, readingIndex: nil, onSelect: { _ in })
        let reader = try contentsController(in: readerSheet)
        readerContents = reader
        XCTAssertEqual(
            reader.navigationItem.prompt, expectedPrompt,
            "Reader contents must observe the same active download started from the full player fallback")
        let readerRow1 = reader.tableView(reader.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(
            readerRow1.accessibilityValue, L10n.string("toc.audioPreparing"),
            "Unconverted chapter started from the full player fallback must show preparing state in reader contents")

        try triggerMenuAction(L10n.string("chapterList.cancelDownloads"), in: reader)
        for _ in 0..<100 where contents.navigationItem.prompt != nil || reader.navigationItem.prompt != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(contents.navigationItem.prompt)
        XCTAssertNil(reader.navigationItem.prompt)
    }

    private func triggerMenuAction(_ title: String, in controller: TocScreenController) throws {
        let menu = try XCTUnwrap(controller.navigationItem.leftBarButtonItem?.menu)
        let action = try XCTUnwrap(menu.children.compactMap { $0 as? UIAction }.first { $0.title == title })
        let button = UIButton()
        button.addAction(action, for: .touchUpInside)
        button.sendActions(for: .touchUpInside)
    }

    private func contentsController(in sheet: UIViewController?) throws -> TocScreenController {
        let navigation = try XCTUnwrap(sheet as? UINavigationController)
        let controller = try XCTUnwrap(navigation.topViewController as? TocScreenController)
        controller.loadViewIfNeeded()
        return controller
    }
}
#endif
