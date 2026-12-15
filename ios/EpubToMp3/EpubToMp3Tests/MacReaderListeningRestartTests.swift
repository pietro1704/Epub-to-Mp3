#if os(macOS)
import AppKit
import AVFoundation
import XCTest
@testable import EpubToMp3

@MainActor
final class MacReaderListeningRestartTests: XCTestCase {
    func testOptInStartCapturesTextPositionBeforeAsyncBookAccess() async throws {
        guard ProcessInfo.processInfo.environment["EPUB2MP3_NATIVE_TTS_TEST"] == "1" else {
            throw XCTSkip("Enable EPUB2MP3_NATIVE_TTS_TEST=1 for installed local speech through the real Rust runtime.")
        }
        let suite = "MacReaderCapturedText.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let source = try EpubFixture.createWithChapters((0..<12).map { "First known words in source chapter \($0 + 1)." })
        let book = try library.importBook(from: source)
        let missingModels = directory.appendingPathComponent("missing-models")
        try FileManager.default.createDirectory(at: missingModels, withIntermediateDirectories: true)
        let settings = AppSettings(defaults: defaults)
        settings.selectSecondaryNarration(.systemDefault)
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(
            with: ConverterFFIAdapter().openBook(at: source).metadataJSON) as? [String: Any])
        let chapters = try XCTUnwrap(metadata["chapters"] as? [[String: Any]])
        let count = try XCTUnwrap(chapters[10]["textChars"] as? Int)
        let standard = UserDefaults.standard
        let keys = ["reader.recentTool.v1", ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.currentBookIDDefaultsKey, AudioPlayer.currentChapterIndexDefaultsKey]
        let saved = keys.map { standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        var offset: Int?
        let completed = expectation(description: "The captured source remainder is persisted")
        var session: MacReaderPlaybackSession!
        session = MacReaderPlaybackSession(settings: settings, library: library,
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { url, jobID, start, _, control, options, _, _, _ in
                defer { session.cancel() }
                var scoped = options ?? ConversionOptions()
                scoped.language = "en"
                scoped.modelsRoot = missingModels.path
                let result = try await RustConversionCoordinator.executeStreaming(bookURL: url,
                    jobID: jobID, chapterStart: start, chapterEnd: start, control: control, options: scoped,
                    onProgress: nil, onChapterCompleted: nil, onAudioChunk: nil)
                offset = try result.snapshot().chapterProgress?.first?.textOffset
                completed.fulfill()
                return result
            })
        defer {
            session.cancel()
            session = nil
            player.stop()
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory] { try? FileManager.default.removeItem(at: url) }
        }
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(10, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.2, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        session.start(owner: self)
        standard.set(11, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.9, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        await fulfillment(of: [completed], timeout: 20)
        XCTAssertEqual(offset, Int((Double(count) * 0.2).rounded(.down)))
        XCTAssertNotEqual(offset, Int((Double(count) * 0.9).rounded(.down)))
    }

    /// SHARED-A6: every iOS reader Play brings back a dismissed mini player and lists the book's chapters
    /// while the audio is prepared; the Mac session did neither.
    func testReaderPlayRestoresADismissedMiniPlayerAndListsTheChapters() async throws {
        let suite = "mac-listening-entry-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let source = try EpubFixture.createWithChapters(["First chapter.", "Second chapter."])
        let book = try library.importBook(from: source)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: ReaderLocation(defaults: defaults))
        LocalFulltextCache.save(EbookFulltext(jobId: book.id, bookTitle: "Book", bookAuthor: nil, chapters: [
            NativeReaderTestHarness.chapter("First chapter.", index: 1, name: "One"),
            NativeReaderTestHarness.chapter("Second chapter.", index: 2, name: "Two"),
        ]), bookId: book.id)
        let submitted = expectation(description: "Listening job submitted")
        var session: MacReaderPlaybackSession!
        session = MacReaderPlaybackSession(settings: AppSettings(defaults: defaults), library: library,
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, _, _, _, _, _, _, _, _ in
                submitted.fulfill()
                try await Task.sleep(nanoseconds: 5_000_000_000)
                throw CancellationError()
            })
        defer {
            session.cancel()
            session = nil
            player.stop()
            MiniPlayerDismissal().allowPlayback(bookID: book.id)
            LocalFulltextCache.evict(bookId: book.id)
            defaults.removePersistentDomain(forName: suite)
            for url in [root, source] { try? FileManager.default.removeItem(at: url) }
        }
        player.location.setReadingBook(book.id)
        player.location.setReaderAnchor(chapter: 0, pageRatio: 0)
        MiniPlayerDismissal().dismiss(bookID: book.id)
        XCTAssertTrue(MiniPlayerDismissal().isDismissed(bookID: book.id))

        session.start(owner: self)
        await fulfillment(of: [submitted], timeout: 5)

        XCTAssertFalse(MiniPlayerDismissal().isDismissed(bookID: book.id))
        XCTAssertEqual(player.snapshot?.chapterProgress?.compactMap(\.name), ["One", "Two"])
    }

    func testStartCapturesChapterBeforeAsyncBookAccess() async throws {
        let suite = "MacReaderCapturedStart.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let source = try EpubFixture.createWithChapters((0..<12).map { "Source chapter \($0 + 1)." })
        let book = try library.importBook(from: source)
        let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
        var submittedChapter: Int32?
        let submitted = expectation(description: "Captured reader request arrives")
        var session: MacReaderPlaybackSession!
        session = MacReaderPlaybackSession(settings: AppSettings(defaults: defaults), library: library,
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, _, start, _, _, _, _, _, _ in
                submittedChapter = start
                submitted.fulfill()
                session.cancel()
                throw CancellationError()
            })
        defer {
            session.cancel()
            player.stop()
            session = nil
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory] { try? FileManager.default.removeItem(at: url) }
        }
        defaults.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        defaults.set(10, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        defaults.set(0.2, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        session.start(owner: self)
        // This navigation happens before the MainActor task can open the file.
        defaults.set(11, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        defaults.set(0.9, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        await fulfillment(of: [submitted], timeout: 5)
        XCTAssertEqual(submittedChapter, 10, "An accepted Play intent must retain its selected source chapter.")
    }

    func testBottomBarPlayAfterChapterElevenSelectionStartsANewSourceJob() async throws {
        let suite = "MacReaderChapterPlay.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = try EpubFixture.createWithChapters((0..<12).map { index in
            String(repeating: "Source chapter \(index + 1) opening words. ", count: 40)
        })
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory.appendingPathComponent("books"))
        let book = try library.importBook(from: source)
        let standard = UserDefaults.standard
        let keys = ["reader.recentTool.v1", ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.readerCurrentSentenceIdDefaultsKey, AudioPlayer.currentBookIDDefaultsKey,
            AudioPlayer.currentChapterIndexDefaultsKey, "readerProgress.v1", "readerWarmBookIDs.v1"]
        let saved = keys.map { standard.object(forKey: $0) }
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.0, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        ReaderProgressStore.save(bookId: book.id, chapterIndex: 0, offsetFraction: 0)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        let audio = directory.appendingPathComponent("old-chapter.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480_000))
        samples.frameLength = samples.frameCapacity
        try XCTUnwrap(samples.floatChannelData?[0]).initialize(repeating: 0, count: Int(samples.frameLength))
        do { let file = try AVAudioFile(forWriting: audio, settings: format.settings); try file.write(from: samples) }
        let oldChapter = JobSnapshot.Chapter(index: 0, name: "Source chapter 1", status: "completed",
            downloadUrl: audio.path, chars: 1300, charsProcessed: 1300, progressRatio: 1,
            durationSeconds: 60, startedAt: nil, completedAt: nil)
        let followingAudio = directory.appendingPathComponent("following-chapter.wav")
        try FileManager.default.copyItem(at: audio, to: followingAudio)
        let followingChapter = JobSnapshot.Chapter(index: 1, name: "Source chapter 2", status: "completed",
            downloadUrl: followingAudio.path, chars: 1300, charsProcessed: 1300, progressRatio: 1,
            durationSeconds: 60, startedAt: nil, completedAt: nil)
        let oldSnapshot = JobSnapshot(jobId: suite, state: "finished", bookTitle: "Chapter navigation",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil, language: nil,
            progressPercent: 100, chaptersTotal: 2, chaptersCompleted: 2, chapterProgress: [oldChapter, followingChapter],
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil)
        library.recordConversion(jobId: suite, for: book.id)
        player.play(snapshot: oldSnapshot, restoreAutoplay: false)
        var submissions: [(jobID: String, chapter: Int32)] = []
        var pending: [CheckedContinuation<RustConversionCoordinator.Result, Error>] = []
        let root = MacAppKitRootController(settings: AppSettings(defaults: defaults), library: library,
            player: player, bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, jobID, start, _, _, _, _, _, _ in
                submissions.append((jobID, start))
                return try await withCheckedThrowingContinuation { pending.append($0) }
            })
        let window = NSWindow(contentViewController: root)
        window.setContentSize(NSSize(width: 1000, height: 750))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let retired = try JSONDecoder().decode(JobSnapshot.self, from: Data(#"{"jobId":"retired-fixture","state":"cancelled"}"#.utf8))
        defer {
            for presented in root.presentedViewControllers ?? [] { root.dismiss(presented) }
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            player.setSnapshot(retired)
            player.stop()
            pending.forEach { $0.resume(throwing: CancellationError()) }
            window.orderOut(nil)
            window.contentViewController = nil
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            for url in [source, directory] { try? FileManager.default.removeItem(at: url) }
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        root.showReader(bookID: book.id)
        for _ in 0..<100 where !descendants(root.view).contains(where: {
            ($0 as? NSTextView)?.string.contains("Source chapter 1 opening words.") == true
        }) { try await Task.sleep(nanoseconds: 50_000_000) }
        let item = try XCTUnwrap(player.services.queue.player?.currentItem)
        for _ in 0..<30 where item.status == .unknown { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(item.status, .readyToPlay)
        player.resume()
        player.pause()
        // The reader publishes what it shows on the next main-queue turn; a person cannot click sooner.
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<60 where !condition() { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        try await waitUntil { player.readerPairing.isPaired }
        let play = try XCTUnwrap(descendants(root.view).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("togglePlayback") })
        play.performClick(nil)
        XCTAssertTrue(player.isPlaying, "Unchanged reader location must resume the existing audio.")
        XCTAssertTrue(submissions.isEmpty)
        // Advancing the real audio queue does not move the reader's anchor.
        player.nextChapter()
        for _ in 0..<30 where player.currentChapterIndex != 1 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(player.currentChapterIndex, 1)
        // The reader follows the narration into the next chapter.
        try await waitUntil {
            standard.integer(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey) == 1
                && player.readerPairing.isPaired
        }
        play.performClick(nil)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(standard.integer(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey), 1)
        play.performClick(nil)
        for _ in 0..<10 where !player.isPlaying { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(submissions.isEmpty, "Audio advancement must not be mistaken for a new reader chapter selection.")
        XCTAssertEqual(player.snapshot?.jobId, suite)
        guard submissions.isEmpty else { return }
        XCTAssertTrue(player.isPlaying)
        play.performClick(nil)
        XCTAssertFalse(player.isPlaying)
        let command = try XCTUnwrap(MacReaderToolControl.find(.contents, in: root.view))
        // `showTOC` presents nothing until the book's full text has loaded, and that happens a little
        // after the first page is on screen (visibly later in a loaded full-suite run). Ask again
        // until the contents list is up instead of asking once.
        func contentsTable() -> NSTableView? {
            NSApp.windows.flatMap { $0.contentView.map(descendants) ?? [] }
                .compactMap { $0 as? NSTableView }.first { $0.numberOfRows == 12 }
        }
        for _ in 0..<100 where contentsTable() == nil {
            _ = command.send()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let table = try XCTUnwrap(contentsTable(), "The contents list must appear")
        table.selectRowIndexes(IndexSet(integer: 10), byExtendingSelection: false)
        for _ in 0..<100 where standard.integer(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey) != 10 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(standard.integer(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey), 10)
        try await waitUntil { !player.readerPairing.isPaired }
        XCTAssertFalse(player.readerPairing.isPaired, "Chapter 11 does not show the passage being narrated.")
        play.performClick(nil)
        // As on the iPhone, narration that is off the visible page asks where to play.
        try await waitUntil { window.attachedSheet != nil }
        let choice = try XCTUnwrap(window.attachedSheet, "Play away from the narration must ask where to play")
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(submissions.isEmpty)
        window.endSheet(choice, returnCode: .alertSecondButtonReturn)
        for _ in 0..<30 where submissions.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(submissions.count, 1)
        XCTAssertEqual(submissions.first?.chapter, 10)
        XCTAssertNotEqual(submissions.first?.jobID, suite)
        XCTAssertEqual(player.snapshot?.jobId, submissions.first?.jobID)
    }

    /// MAC-PLAYER-POPS-OVER-READER: iPhone reader Play never opens the full player; only the mini player does.
    func testReaderPlayNeverOpensTheFullPlayerOverTheReader() async throws {
        let suite = "mac-listening-popup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let source = try EpubFixture.createWithChapter(body: "A short synthetic passage.", includeCover: false)
        let book = try library.importBook(from: source)
        let settings = AppSettings(defaults: defaults)
        settings.selectSecondaryNarration(.systemDefault)
        let standard = UserDefaults.standard
        let keys = ["reader.recentTool.v1", ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.currentBookIDDefaultsKey, AudioPlayer.currentChapterIndexDefaultsKey]
        let saved = keys.map { standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        let presentation = PlayerPresentation(defaults: defaults)
        var opened = false
        let watch = presentation.$showingFullPlayer.sink { if $0 { opened = true } }
        let completed = expectation(description: "The whole conversion is delivered")
        let session = MacReaderPlaybackSession(settings: settings, library: library,
            player: player, playerPresentation: presentation,
            conversionExecutor: { url, jobID, start, _, control, options, onProgress, onChapter, onChunk in
                var scoped = options ?? ConversionOptions()
                scoped.language = "en"
                scoped.modelsRoot = root.appendingPathComponent("missing-models").path
                let result = try await RustConversionCoordinator.executeStreaming(bookURL: url,
                    jobID: jobID, chapterStart: start, chapterEnd: start, control: control, options: scoped,
                    onProgress: onProgress, onChapterCompleted: onChapter, onAudioChunk: onChunk)
                completed.fulfill()
                return result
            })
        defer {
            watch.cancel()
            session.cancel()
            player.stop()
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            for url in [root, source] { try? FileManager.default.removeItem(at: url) }
        }
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.0, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        session.start(owner: self)
        await fulfillment(of: [completed], timeout: 60)
        for _ in 0..<100 where player.snapshot?.state != "finished" {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(player.snapshot?.state, "finished", "The completion path must have run")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(opened, "Reader Play must keep the reader visible")
    }

    func testTimelineSeekRestartsMacListeningWithoutLosingPauseOrRequestIdentity() async throws {
        let suite = "mac-listening-seek-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let source = try EpubFixture.createWithChapters(["First paragraph. A later paragraph."])
        let book = try library.importBook(from: source)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let location = player.location
        location.setReadingBook(book.id)
        location.setReaderAnchor(chapter: 0, pageRatio: 0.6)
        let started = expectation(description: "Original listening job")
        let restarted = expectation(description: "Chapter-timeline job")
        var conversions: [CheckedContinuation<RustConversionCoordinator.Result, Error>] = []
        var jobs: [String] = []
        var firstControl: ConverterPlaybackControl?
        let session = MacReaderPlaybackSession(settings: AppSettings(defaults: defaults), library: library,
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, jobID, chapter, _, control, _, _, _, _ in
                XCTAssertEqual(chapter, 0)
                jobs.append(jobID)
                return try await withCheckedThrowingContinuation { continuation in
                    conversions.append(continuation)
                    if jobs.count == 1 {
                        firstControl = control
                        started.fulfill()
                    } else if jobs.count == 2 {
                        restarted.fulfill()
                    }
                }
            })
        defer {
            session.cancel()
            conversions.forEach { $0.resume(throwing: CancellationError()) }
            defaults.removePersistentDomain(forName: suite)
            for url in [root, source] { try? FileManager.default.removeItem(at: url) }
        }

        session.start(owner: self)
        await fulfillment(of: [started], timeout: 5)
        let originalJob = try XCTUnwrap(jobs.first)
        let request = PendingPlaybackSeek.ChapterRequest(id: UUID(), jobID: originalJob,
            chapterIndex: 0, autoplay: false, position: 12)
        player.restoreListeningSeek(request, jobID: originalJob)
        await fulfillment(of: [restarted], timeout: 5)

        let replacementJob = try XCTUnwrap(jobs.last)
        XCTAssertNotEqual(replacementJob, originalJob)
        XCTAssertTrue(try XCTUnwrap(firstControl).isCancellationRequested)
        let navigation = try XCTUnwrap(player.pendingNavigation)
        XCTAssertEqual(navigation.requestID, request.id)
        XCTAssertEqual(navigation.jobID, replacementJob)
        XCTAssertEqual(navigation.target, .chapterTime(12))
        XCTAssertEqual(player.pendingListeningSeek(for: navigation)?.autoplay, false)
        XCTAssertFalse(player.isPlaying)
    }

    func testNewPageRetiresJobControlAndLateProgressAndAudio() async throws {
        let suite = "mac-listening-restart-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let input = try EpubFixture.createWithChapter(body: "First selected words. Second selected words.", includeCover: false)
        let book = try library.importBook(from: input)
        let standard = UserDefaults.standard
        let keys = ["reader.recentTool.v1", ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.currentBookIDDefaultsKey, AudioPlayer.currentChapterIndexDefaultsKey]
        let saved = keys.map { standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        let first = expectation(description: "First page job submitted")
        let second = expectation(description: "Second page job submitted")
        var jobs: [String] = []
        var controls: [ConverterPlaybackControl] = []
        var progress: [(@MainActor @Sendable (RustConversionCoordinator.ConversionProgressEvent) -> Void)?] = []
        var chunks: [(@Sendable (Int, Int, Data) -> Bool)?] = []
        var pending: [CheckedContinuation<RustConversionCoordinator.Result, Error>] = []
        let session = MacReaderPlaybackSession(settings: AppSettings(defaults: defaults), library: library,
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, jobID, _, _, control, _, onProgress, _, onChunk in
                jobs.append(jobID)
                controls.append(control)
                progress.append(onProgress)
                chunks.append(onChunk)
                return try await withCheckedThrowingContinuation { continuation in
                    pending.append(continuation)
                    if jobs.count == 1 { first.fulfill() } else { second.fulfill() }
                }
            })
        defer {
            session.cancel()
            for continuation in pending { continuation.resume(throwing: CancellationError()) }
            player.stop()
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            for url in [root, input] { try? FileManager.default.removeItem(at: url) }
        }
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.2, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        session.start(owner: self)
        await fulfillment(of: [first], timeout: 5)
        standard.set(0.7, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        session.start(owner: self)
        await fulfillment(of: [second], timeout: 5)
        XCTAssertEqual(jobs.count, 2)
        XCTAssertNotEqual(jobs[0], jobs[1])
        XCTAssertTrue(controls[0].isCancellationRequested)
        XCTAssertFalse(controls[1].isCancellationRequested)
        progress[0]?(.init(jobId: jobs[0], state: "running", chapterIndex: 0,
            chaptersTotal: 1, chaptersCompleted: 0, percent: 90, engine: "retired", message: "Retired progress"))
        XCTAssertEqual(player.snapshot?.jobId, jobs[1])
        XCTAssertNotEqual(player.snapshot?.engine, "retired")
        let retiredChunk = chunks[0]
        let accepted = await Task.detached { retiredChunk?(0, 0, Data([1, 2])) }.value
        XCTAssertEqual(accepted, false)
    }
}
#endif
