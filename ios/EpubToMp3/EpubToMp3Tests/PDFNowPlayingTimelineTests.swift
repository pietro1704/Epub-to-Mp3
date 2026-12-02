#if os(iOS)
import PDFKit
import UIKit
import XCTest
@testable import EpubToMp3

/// Streamed narration has no final audio length yet, so the lock screen timeline needs the reader's
/// per-chapter estimates. A PDF must provide them as an EPUB does.
@MainActor
final class PDFNowPlayingTimelineTests: XCTestCase {
    func testOpenPDFProvidesADurationEstimateForEveryNarrationChapter() async throws {
        let suite = "pdf-now-playing-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First", body: "A synthetic first chapter with enough words to last a moment."),
            (heading: "Second", body: "A synthetic second chapter that also has some words.")])
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let book = try library.importBook(from: source)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let controller = BookOpenScreenController(
            book: book, library: library, settings: AppSettings(defaults: defaults),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            player: player, sessionDefaults: defaults)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
            player.stop()
            ReaderProgressStore.evict(bookId: book.id)
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory] { try? FileManager.default.removeItem(at: url) }
        }
        for _ in 0..<100 where controller.playbackChapterCatalog.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let catalog = controller.playbackChapterCatalog
        XCTAssertFalse(catalog.isEmpty, "The PDF must finish loading")

        let estimates = controller.playbackChapterEstimates
        for chapter in catalog {
            XCTAssertGreaterThan(estimates[chapter.index] ?? 0, 0,
                                 "Chapter \(chapter.index) needs a duration for the lock screen timeline")
        }
    }
}

/// IOS-PDF-BAR-PLAY-RESTARTS: over this book's own audio the reader bar Play is the transport Play.
@MainActor
final class ReaderBarPlayTransportTests: XCTestCase {
    func testPDFBarPlayPausesAndResumesTheBooksOwnAudioWithoutANewListening() async throws {
        let suite = "pdf-bar-play-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let source = try PdfFixture.createPlainText(pages: ["A synthetic first passage.", "A second passage."])
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let book = try library.importBook(from: source)
        defaults.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        ReaderToolPreference(defaults: defaults).recent = .listen
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: ReaderLocation(defaults: defaults))
        let controller = BookOpenScreenController(
            book: book, library: library, settings: AppSettings(defaults: defaults),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            player: player, sessionDefaults: defaults)
        var requested = 0
        controller.onPDFPlaybackRequested = { _ in requested += 1 }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).wav")
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
            player.stop()
            ReaderProgressStore.evict(bookId: book.id)
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory, audio] { try? FileManager.default.removeItem(at: url) }
        }
        for _ in 0..<100 where controller.playbackChapterCatalog.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(controller.playbackChapterCatalog.isEmpty, "The PDF must finish loading")
        let navigation = UINavigationItem()
        controller.installNavigationBarButtonItems(in: navigation)
        func pressBarPlay() throws {
            let item = try XCTUnwrap(navigation.rightBarButtonItems?.first {
                $0.accessibilityIdentifier == ReaderTool.listen.accessibilityIdentifier })
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item, for: nil))
        }

        try pressBarPlay()
        XCTAssertEqual(requested, 1, "Without audio, Play starts at the visible page")

        try Self.silentWAV(seconds: 60).write(to: audio)
        let chapter = JobSnapshot.Chapter(index: 0, name: "First", status: "completed",
            downloadUrl: audio.absoluteString, chars: 100, charsProcessed: 100,
            progressRatio: 1, durationSeconds: 60, startedAt: nil, completedAt: nil)
        player.play(snapshot: JobSnapshot(jobId: suite, state: "finished", bookTitle: "PDF bar play",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil,
            language: nil, progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1,
            chapterProgress: [chapter], outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil),
            restoreAutoplay: false)
        player.resume()
        XCTAssertTrue(player.hasLoadedAudioQueue)
        XCTAssertTrue(player.isPlaybackForReaderBook(book.id))
        // The reader publishes whether the visible page holds the narration after the player's change notification.
        for _ in 0..<100 where player.readerPairing.visiblePageHasNarration != true {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(player.readerPairing.visiblePageHasNarration, true, "DIAG pairing owner/paired after wait")

        try pressBarPlay()
        XCTAssertEqual(requested, 1, "Play over this book's audio must not start a new listening")
        XCTAssertFalse(player.isPlaying, "It pauses")

        try pressBarPlay()
        XCTAssertEqual(requested, 1)
        XCTAssertTrue(player.isPlaying, "On the same page it resumes without asking")
        XCTAssertNil(controller.presentedViewController)

        player.stop()
        try pressBarPlay()
        XCTAssertEqual(requested, 2, "After the audio is closed, Play starts at the visible page again")
    }

    /// The full reader also hosts the text follower. With a PDF open it must not pull the page back.
    func testPDFFullReaderKeepsAManualPageTurnWhileNarrating() async throws {
        let suite = "pdf-manual-turn-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First", body: "A synthetic first passage."), (heading: "Second", body: "A second passage."),
            (heading: "Third", body: "A third passage.")])
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let book = try library.importBook(from: source)
        defaults.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .paginated
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: ReaderLocation(defaults: defaults))
        let controller = BookOpenScreenController(
            book: book, library: library, settings: settings,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            player: player, sessionDefaults: defaults)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).wav")
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
            player.stop()
            ReaderProgressStore.evict(bookId: book.id)
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory, audio] { try? FileManager.default.removeItem(at: url) }
        }
        for _ in 0..<100 where controller.playbackChapterCatalog.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(controller.playbackChapterCatalog.isEmpty, "The PDF must finish loading")
        func pdfView(in view: UIView) -> PDFView? {
            (view as? PDFView) ?? view.subviews.lazy.compactMap { pdfView(in: $0) }.first
        }
        let pdf = try XCTUnwrap(pdfView(in: controller.view))
        func visiblePage() -> Int? { pdf.currentPage.flatMap { pdf.document?.index(for: $0) } }

        try Self.silentWAV(seconds: 60).write(to: audio)
        let chapter = JobSnapshot.Chapter(index: 0, name: "First", status: "completed",
            downloadUrl: audio.absoluteString, chars: 100, charsProcessed: 100,
            progressRatio: 1, durationSeconds: 60, startedAt: nil, completedAt: nil)
        player.play(snapshot: JobSnapshot(jobId: suite, state: "finished", bookTitle: "PDF manual turn",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil,
            language: nil, progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1,
            chapterProgress: [chapter], outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil),
            restoreAutoplay: false)
        player.resume()
        for _ in 0..<15 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(player.isPlaying && player.isPlaybackForReaderBook(book.id))
        XCTAssertEqual(visiblePage(), 0, "The narration starts on the first page")

        pdf.goToNextPage(nil)
        for _ in 0..<20 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(visiblePage(), 1, "A manual page turn must not be undone by following")
    }

    private static func silentWAV(seconds: Int) -> Data {
        let rate: UInt32 = 8_000, length = rate * UInt32(seconds) * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + length)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(length); data.append(Data(count: Int(length)))
        return data
    }
}
#endif
