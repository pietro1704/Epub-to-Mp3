#if canImport(AVFoundation) && canImport(MediaPlayer)
#if os(macOS)
import AppKit
#endif
import AVFoundation
import XCTest
@testable import EpubToMp3

/// A finished chapter file admitted whole into the streamed queue, as segment 0 of its chapter, must
/// behave like any streamed chapter: it can be sought, marked, navigated, paused and resumed.
@MainActor
final class ReadyChapterSegmentPlaybackTests: XCTestCase {
    private var player: AudioPlayer!
    private var defaults: UserDefaults!
    private var suite = ""

    /// About 31 s of real constant-bitrate MP3: MP3 frames can be joined end to end.
    private var chapterAudio: Data {
        (0..<100).reduce(into: Data()) { data, _ in data.append(LegacyAudioImportFixture.audio) }
    }

    private var expectedDuration: TimeInterval = 0

    /// A paused listening session whose chapters 0 and 1 are whole finished files.
    private func streamedReadyChapters() async throws {
        suite = "ready-segment-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                             location: ReaderLocation(defaults: defaults))
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).mp3")
        defer { try? FileManager.default.removeItem(at: probe) }
        try chapterAudio.write(to: probe)
        expectedDuration = try await AVURLAsset(url: probe).load(.duration).seconds
        XCTAssertGreaterThan(expectedDuration, 20)

        player.play(snapshot: snapshot(ready: false), restoreAutoplay: false)
        for chapter in 0..<2 {
            let admitted = await player.enqueueSegmentAsync(data: chapterAudio, chapterIndex: chapter, segmentIndex: 0)
            XCTAssertTrue(admitted)
        }
        player.updateSnapshot(snapshot(ready: true))
        let item = try XCTUnwrap(player.services.queue.player?.currentItem)
        try await waitUntil("the ready chapter to load") { item.status == .readyToPlay }
    }

    private func snapshot(ready: Bool) -> JobSnapshot {
        let chapters = (0..<2).map { index in
            JobSnapshot.Chapter(index: index, name: "Chapter \(index)", status: ready ? "completed" : "pending",
                downloadUrl: nil, chars: 100, charsProcessed: ready ? 100 : 0, progressRatio: ready ? 1 : 0,
                durationSeconds: ready ? expectedDuration : nil, startedAt: nil, completedAt: nil)
        }
        return JobSnapshot(jobId: suite, state: "running", bookTitle: "Book", bookAuthor: nil,
            coverUrl: nil, coverMimeType: nil, engine: "piper", voice: nil, language: nil,
            progressPercent: 0, chaptersTotal: 2, chaptersCompleted: ready ? 2 : 0, chapterProgress: chapters,
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: 0)
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private var itemSeconds: TimeInterval {
        player.services.queue.player?.currentItem?.currentTime().seconds ?? -1
    }

    private func seek(to seconds: TimeInterval) async throws {
        player.seek(to: seconds)
        try await waitUntil("the seek to \(seconds) s") { !player.isSeeking && abs(itemSeconds - seconds) < 0.5 }
    }

    override func tearDown() async throws {
        player?.stop()
        defaults?.removePersistentDomain(forName: suite)
    }

    func testSeekInsideAReadyChapterLandsOnTheChosenPlaceAndMarksIt() async throws {
        try await streamedReadyChapters()
        XCTAssertEqual(player.services.segments.confirmedEnd(for: 0, snapshot: snapshot(ready: true)) ?? 0,
                       expectedDuration, accuracy: 0.01)

        try await seek(to: 18)

        XCTAssertEqual(player.positionSeconds, 18, accuracy: 0.5)
        XCTAssertFalse(player.isPositionApproximate)
        // What the sentence marker reads: the reader chapter, and file time counted from the chapter start.
        let location = try XCTUnwrap(ReaderPlaybackLocation(player: player))
        XCTAssertEqual(location.chapterIndex, 0)
        XCTAssertEqual(location.seconds, 18, accuracy: 0.5)
        XCTAssertEqual(location.textOffset, 0)

        try await seek(to: 4)
        XCTAssertEqual(player.positionSeconds, 4, accuracy: 0.5, "Going back stays inside the same file")
    }

    /// Going back needs the listening session, which restarts its job: see `ReadyChapterListeningTests`.
    func testNextChapterMovesToTheFollowingReadyChapter() async throws {
        try await streamedReadyChapters()
        try await seek(to: 12)

        player.nextChapter()
        try await waitUntil("chapter 1") { !player.isSeeking && player.currentChapterIndex == 1 }
        XCTAssertEqual(player.positionSeconds, 0, accuracy: 0.5)
    }

    func testPauseAndResumeKeepThePlaceInAReadyChapter() async throws {
        try await streamedReadyChapters()
        try await seek(to: 12)

        player.resume()
        try await waitUntil("playback to advance") { itemSeconds > 12.2 }
        player.pause()
        let paused = player.positionSeconds
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(paused, itemSeconds, accuracy: 1)

        player.resume(rewindingAfterPause: false)
        try await waitUntil("playback to go on") { itemSeconds > paused + 0.2 }
        XCTAssertEqual(player.currentChapterIndex, 0)
    }
}

/// SWIFT-REUSE-MANUAL-CHAPTER: a chapter converted on its own plays as it is; only what follows is synthesized.
@MainActor
final class ReadyChapterListeningTests: XCTestCase {
    private struct Failure: Error {}

    /// A book of `chapters` chapters whose first `ready` ones were converted by a manual job.
    @MainActor
    private final class Fixture {
        let id: String
        let manualJob = UUID().uuidString
        let chapters: Int
        let defaults: UserDefaults
        let root: URL
        let ready: [URL]
        let player: AudioPlayer
        /// One gate per job: cancelling a job's wait ends its own stream only.
        private var release: AsyncStream<Void>.Continuation?
        private(set) var starts: [Int32] = []
        private(set) var job: String?
        private(set) var start: Int32?
        private(set) var chunk: (@Sendable (Int, Int, Data) -> Bool)?
        private(set) var completed: (@MainActor @Sendable (RustConversionCoordinator.ChapterCompletionEvent) -> Void)?
        var fails = false
        private(set) var failures = 0
        private(set) var recorded: [String] = []
        private var otherJobs: [String] = []
        lazy var session = ReaderListeningSession(
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { [weak self] _, job, start, _, _, _, _, completed, chunk in
                // A test can end while its job is still waiting; the fixture is gone by then.
                guard let self else { throw Failure() }
                let (gate, release) = AsyncStream<Void>.makeStream()
                self.release = release
                self.job = job; self.start = start; self.completed = completed; self.chunk = chunk
                self.starts.append(start)
                for await _ in gate { }
                try Task.checkCancellation()
                if self.fails { throw Failure() }
                let produced = (Int(start)..<self.chapters).map {
                    ["sourceIndex": $0, "filename": "made\($0).mp3", "title": "Chapter \($0)", "textChars": 330]
                        as [String: Any]
                }
                let manifest = try JSONSerialization.data(withJSONObject: ["manifest": [
                    "jobId": job, "title": "Book", "author": "Author", "chapters": produced]])
                return .init(jobID: job, manifestJSON: manifest, outputDirectory: self.root)
            },
            currentBookID: { [id] in id }, openBook: { [root] _ in root },
            recordConversion: { [weak self] job, _ in self?.recorded.append(job) },
            reportFailure: { [weak self] _ in self?.failures += 1 })

        /// About 31 s of real constant-bitrate MP3.
        static let audio = (0..<100).reduce(into: Data()) { data, _ in data.append(LegacyAudioImportFixture.audio) }

        static func options(language: String? = nil) -> ConversionOptions {
            var options = ConversionOptions()
            options.ttsPreferences = TtsPreferences(
                primary: .init(engine: "piper", modelID: "pt_BR-faber-medium", voice: nil),
                secondary: nil, allowOnlineFallback: false)
            options.language = language
            return options
        }

        init(chapters: Int = 2, ready readyCount: Int = 1, recordsOptions: Bool = true,
             loadsManualJob: Bool = true, bookID: String? = nil) throws {
            id = bookID ?? "ready-listen-\(UUID().uuidString)"
            self.chapters = chapters
            defaults = try XCTUnwrap(UserDefaults(suiteName: id))
            root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let manual = RustConversionOutputStore.defaultRoot.appendingPathComponent(manualJob)
            ready = (0..<readyCount).map { manual.appendingPathComponent("chapter\($0).mp3") }
            try Self.writeJob(manualJob, book: id, chapters: Array(0..<readyCount))
            let text = (0..<10).map { "Sentence number \($0) stays here. " }.joined()
            LocalFulltextCache.save(EbookFulltext(jobId: id, bookTitle: "Book", bookAuthor: nil,
                chapters: (0..<chapters).map { NativeReaderTestHarness.chapter(text, index: $0 + 1) }), bookId: id)
            player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: ReaderLocation(defaults: defaults))
            defaults.set(id, forKey: ReaderLocation.Key.readingBook)
            defaults.set(0, forKey: ReaderLocation.Key.readerChapter)
            try Self.sameNumbering(on: player)
            if recordsOptions { try recordOptions(manualJob) }
            let progress = ready.enumerated().map { index, url in
                JobSnapshot.Chapter(index: index, name: "Chapter \(index)", status: "completed",
                    downloadUrl: url.path, chars: text.count, charsProcessed: text.count, progressRatio: 1,
                    durationSeconds: nil, startedAt: nil, completedAt: nil)
            }
            guard loadsManualJob else { return }
            player.play(snapshot: JobSnapshot(jobId: manualJob, state: "finished", bookTitle: "Book",
                bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "piper",
                voice: "pt_BR-faber-medium", language: nil, progressPercent: 100, chaptersTotal: readyCount,
                chaptersCompleted: readyCount, chapterProgress: progress, outputs: nil, logUrl: nil,
                error: nil, lastActivityAt: nil, chapterIndexBase: 0, sourceChaptersTotal: chapters),
                restoreAutoplay: false)
        }

        /// A finished job as the coordinator leaves it on disk.
        static func writeJob(_ job: String, book: String, chapters: [Int]) throws {
            let directory = RustConversionOutputStore.defaultRoot.appendingPathComponent(job)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for index in chapters { try audio.write(to: directory.appendingPathComponent("chapter\(index).mp3")) }
            try JSONSerialization.data(withJSONObject: ["version": 1, "bookID": book, "jobID": job])
                .write(to: directory.appendingPathComponent(".apple-output-owner.json"))
            try JSONSerialization.data(withJSONObject: ["jobId": job, "title": "Book", "author": "Author",
                "usedSelections": [["engine": "piper", "modelID": "pt_BR-faber-medium"]],
                "chapters": chapters.map {
                    ["sourceIndex": $0, "filename": "chapter\($0).mp3", "title": "Chapter \($0)", "textChars": 330]
                        as [String: Any]
                }]).write(to: directory.appendingPathComponent("manifest.json"))
        }

        /// Where the reader has each converter chapter of this book, as the app reads it from the file.
        static func map(_ coreToReader: [Int: Int]) throws -> ReaderConversionChapterMap {
            try JSONDecoder().decode(ReaderConversionChapterMap.self, from: JSONEncoder().encode(
                ["coreToReader": coreToReader, "coreTextChars": [:]]))
        }

        /// Both lists number the chapters alike.
        static func sameNumbering(on player: AudioPlayer) throws {
            let same = try map(Dictionary(uniqueKeysWithValues: (0..<8).map { ($0, $0) }))
            player.playbackClock.audioOutput.converterChapterMap = { _ in same }
        }

        func recordOptions(_ job: String, language: String? = nil) throws {
            JobOptionsRecord.write(
                try JobOptionsRecord.effective(Self.options(language: language), bookID: id), jobID: job)
        }

        /// The job a later listening left as the book's last one.
        func laterJob(chapters: [Int], language: String? = nil) throws -> String {
            let job = UUID().uuidString
            otherJobs.append(job)
            try Self.writeJob(job, book: id, chapters: chapters)
            try recordOptions(job, language: language)
            return job
        }

        /// An earlier run of the app heard the ready chapter 0 up to `seconds` and was closed.
        func closeTheAppHearingTheReadyChapter(at seconds: TimeInterval) async throws {
            defaults.set(id, forKey: ReaderLocation.Key.playingBook)
            defaults.set(0, forKey: PlaybackResumeRewind.microRewindKey)
            try await wait("the ready audio") { player.services.queue.player?.currentItem?.status == .readyToPlay }
            player.seek(to: seconds)
            try await wait("the seek") { !player.isSeeking && abs(player.positionSeconds - seconds) < 1 }
            player.persistResumePoint(force: true)
            player.stop()
        }

        /// The next run restores from disk; returns its player once it decided.
        func reopen(lastJobID: String, savedChapter: Int = 0) async -> AudioPlayer {
            let next = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                   location: ReaderLocation(defaults: defaults))
            try? Self.sameNumbering(on: next)
            let read = XCTestExpectation(description: "the audio on disk was read")
            PlaybackRelaunchRestoration.restore(
                bookID: id, player: next, owner: self, isListeningActive: { false },
                loadSnapshot: { [id] in
                    let snapshot = await PlaybackRelaunchRestoration.persistedSnapshot(
                        bookID: id, engine: "piper", conversionJobID: lastJobID, savedChapter: savedChapter,
                        converterMap: next.playbackClock.audioOutput.converterChapterMap)
                    read.fulfill()
                    return snapshot
                },
                onRestored: {})
            _ = await XCTWaiter.fulfillment(of: [read], timeout: 10)
            try? await Task.sleep(nanoseconds: 500_000_000)
            return next
        }

        func listen(ratio: Double = 0.6, language: String? = nil, lastJobID: String? = nil) {
            var book = BookEntity(id: id, title: "Book", bookmark: Data([1]),
                displayFilename: "book.epub", addedAt: Date())
            book.lastJobId = lastJobID ?? manualJob
            session.start(book: book, priority: 0, pageRatio: ratio,
                catalog: (0..<chapters).map { (index: $0, title: "Chapter \($0)") },
                conversionOptions: Self.options(language: language), presentsFullPlayer: false)
        }

        func wait(_ what: String, _ condition: () -> Bool) async throws {
            let deadline = Date().addingTimeInterval(20)
            while !condition() {
                if Date() > deadline { XCTFail("Timed out waiting for \(what)"); throw Failure() }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

        /// One streamed chunk of chapter `index`, which stays unfinished.
        func stream(_ index: Int) async throws {
            let deliver = try XCTUnwrap(chunk)
            let data = Self.audio
            let accepted = await Task.detached { deliver(index, 0, data) }.value
            XCTAssertTrue(accepted)
        }

        /// The job produces chapter `index`: one streamed chunk, then the finished file.
        func produce(_ index: Int) async throws {
            try await stream(index)
            try XCTUnwrap(completed)(.init(jobId: try XCTUnwrap(job), bookTitle: "Book", bookAuthor: "Author",
                chapterIndex: index, chaptersTotal: chapters, chaptersCompleted: 1,
                chapterTitle: "Chapter \(index)", filename: "made\(index).mp3",
                audioPath: root.appendingPathComponent("made\(index).mp3"), textChars: 330))
        }

        func finish() { release?.finish() }

        var readyFilesAreUntouched: Bool { ready.allSatisfy { (try? Data(contentsOf: $0)) == Self.audio } }

        func close() {
            finish()
            session.cancel()
            player.stop()
            for job in [manualJob] + otherJobs {
                try? FileManager.default.removeItem(
                    at: RustConversionOutputStore.defaultRoot.appendingPathComponent(job))
            }
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testOnlyTheFollowingChapterIsSynthesizedAndPlaybackReachesItWithoutSkipping() async throws {
        let f = try Fixture(); defer { f.close() }
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 1, "The ready chapter must not be synthesized again")
        try await f.wait("the ready audio at the chosen place") {
            f.player.services.queue.player?.currentItem != nil && !f.player.isSeeking
                && abs(f.player.positionSeconds - 19) < 4
        }
        XCTAssertEqual(f.player.currentChapterIndex, 0)
        XCTAssertNotEqual(f.player.snapshot?.jobId, f.manualJob)

        try await f.produce(1)
        XCTAssertEqual(f.player.currentChapterIndex, 0, "The ready chapter plays to its end")
        XCTAssertTrue(f.player.finishCurrentSegment())
        XCTAssertEqual(f.player.currentChapterIndex, 1)

        f.finish()
        try await f.wait("the final files") { f.player.snapshot?.state == "finished" }
        XCTAssertEqual(f.player.snapshot?.playableChapters.map(\.index), [0, 1])
        XCTAssertEqual(f.player.snapshot?.playableChapters.first?.downloadUrl, f.ready[0].path)
        XCTAssertEqual(f.player.currentChapterIndex, 1, "The handoff keeps the chapter being heard")
        f.session.cancel()
        f.player.stop()
        XCTAssertTrue(f.readyFilesAreUntouched)
    }

    func testEveryReadyChapterInARowIsReused() async throws {
        let f = try Fixture(chapters: 3, ready: 2); defer { f.close() }
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 2)
        try await f.wait("both ready chapters") { f.player.services.segments.files.count == 2 }
        XCTAssertTrue(f.player.finishCurrentSegment())
        XCTAssertEqual(f.player.currentChapterIndex, 1)
    }

    func testReadyChapterKeepsPlayingAndStaysOnDiskWhenTheFollowingSynthesisFails() async throws {
        let f = try Fixture(); defer { f.close() }
        f.fails = true
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 1)
        try await f.wait("the ready audio") { f.player.services.segments.files.count == 1 && !f.player.isSeeking }
        f.finish()
        try await f.wait("the failure") { f.failures == 1 }
        XCTAssertNotNil(f.player.services.queue.player?.currentItem)
        XCTAssertEqual(f.player.currentChapterIndex, 0)
        XCTAssertTrue(f.readyFilesAreUntouched)
    }

    func testTheLastReadyChapterOpensNoJob() async throws {
        let f = try Fixture(chapters: 1); defer { f.close() }
        f.listen()
        try await f.wait("the ready audio") { f.player.services.queue.player?.currentItem != nil }
        XCTAssertNil(f.start)
        f.session.cancel()
        f.player.stop()
        XCTAssertTrue(f.readyFilesAreUntouched)
    }

    /// Listens from the ready chapter 0 and moves on to chapter 1, which releases chapter 0's queued copy.
    private func moveOnFromTheReadyChapter(_ f: Fixture) async throws {
        f.session.observePlayback()
        f.listen()
        try await f.wait("the job") { f.start != nil }
        try await f.wait("the ready audio") { f.player.services.segments.files.count == 1 && !f.player.isSeeking }
        try await f.stream(1)
        XCTAssertTrue(f.player.finishCurrentSegment())
        XCTAssertEqual(f.player.currentChapterIndex, 1)
        XCTAssertTrue(f.player.services.segments.isReleased(chapter: 0))
    }

    func testGoingBackPlaysTheReadyFileWithoutWaitingForTheNewJob() async throws {
        let f = try Fixture(); defer { f.close() }
        try await moveOnFromTheReadyChapter(f)

        f.player.previousChapter()

        // The new job stays blocked and delivers nothing.
        try await f.wait("the ready chapter again") {
            f.starts.count == 2 && f.player.currentChapterIndex == 0 && !f.player.isSeeking
                && f.player.services.queue.player?.currentItem != nil
        }
        XCTAssertEqual(f.starts, [1, 1], "The ready chapter is never synthesized")
        XCTAssertEqual(f.player.positionSeconds, 0, accuracy: 1)
        XCTAssertTrue(f.player.isPlaying)
        XCTAssertTrue(f.readyFilesAreUntouched)
    }

    func testGoingBackWhilePausedStaysPaused() async throws {
        let f = try Fixture(); defer { f.close() }
        try await moveOnFromTheReadyChapter(f)
        f.player.pause()

        f.player.previousChapter()

        try await f.wait("the ready chapter again") {
            f.starts.count == 2 && f.player.currentChapterIndex == 0 && !f.player.isSeeking
                && f.player.services.queue.player?.currentItem != nil
        }
        XCTAssertFalse(f.player.isPlaying)
    }

    func testGoingBackToAChapterWithoutAFinishedFileRestartsTheJobThere() async throws {
        let f = try Fixture(chapters: 3); defer { f.close() }
        try await moveOnFromTheReadyChapter(f)
        try await f.stream(2)
        XCTAssertTrue(f.player.finishCurrentSegment())
        XCTAssertEqual(f.player.currentChapterIndex, 2)

        f.player.previousChapter()

        try await f.wait("the job for chapter 1") { f.starts.count == 2 }
        XCTAssertEqual(f.starts, [1, 1])
        try await f.stream(1)
        try await f.wait("chapter 1 again") {
            f.player.currentChapterIndex == 1 && !f.player.isSeeking
                && f.player.services.queue.player?.currentItem != nil
        }
    }

    private func queuedFiles(_ player: AudioPlayer) -> [String] {
        (player.services.queue.player?.items() ?? []).compactMap {
            ($0.asset as? AVURLAsset)?.url.lastPathComponent
        }
    }

    func testRelaunchOpensAChapterKeptByAnOlderJobAtTheSavedPlace() async throws {
        let f = try Fixture(chapters: 3); defer { f.close() }
        try await f.closeTheAppHearingTheReadyChapter(at: 15)
        let later = try f.laterJob(chapters: [1, 2])

        let reopened = await f.reopen(lastJobID: later)
        defer { reopened.stop() }

        XCTAssertEqual(reopened.snapshot?.playableChapters.map(\.index), [0, 1, 2])
        XCTAssertEqual(reopened.currentChapterIndex, 0)
        XCTAssertEqual(reopened.snapshot?.jobId, later,
                       "Play recognizes the queue as this book's, as it does the last job's own")
        try await f.wait("the saved time") { abs(reopened.positionSeconds - 15) < 1 }
        XCTAssertEqual(queuedFiles(reopened).prefix(2), ["chapter0.mp3", "chapter1.mp3"],
                       "The older file is followed by the newer job's first chapter")
        XCTAssertTrue(f.readyFilesAreUntouched)
    }

#if os(macOS)
    /// The app's own restoration and Play button: no page was touched since the relaunch.
    func testMacPlayAfterARelaunchContinuesTheChapterKeptByAnOlderJob() async throws {
        let suite = "ReadyRelaunch.\(UUID().uuidString)"
        let libraryDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let library = LibraryStore(defaults: libraryDefaults, defaultsKey: "library", importDirectory: directory)
        let input = try EpubFixture.createWithChapter(body: "A relaunch fixture. \(suite)", includeCover: false)
        defer {
            libraryDefaults.removePersistentDomain(forName: suite)
            for url in [directory, input] { try? FileManager.default.removeItem(at: url) }
        }
        let book = try library.importBook(from: input)
        let f = try Fixture(chapters: 3, loadsManualJob: false, bookID: book.id); defer { f.close() }
        let later = try f.laterJob(chapters: [1, 2])
        library.recordConversion(jobId: later, for: book.id)
        f.defaults.set(book.id, forKey: ReaderLocation.Key.playingBook)
        f.defaults.set(0, forKey: ReaderLocation.Key.playingChapter)
        f.defaults.set(0, forKey: PlaybackResumeRewind.microRewindKey)
        ResumeStore(storage: UserDefaultsResumeStorage(defaults: f.defaults)).save(
            jobId: ResumeStore.bookJobId(book.id), chapterIndex: 0, position: 15, heard: true)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: f.defaults)),
                                 location: ReaderLocation(defaults: f.defaults))
        try Fixture.sameNumbering(on: player)
        var newJobs = 0
        let root = MacAppKitRootController(settings: AppSettings(defaults: f.defaults), library: library,
            player: player, bookmarkStore: BookmarkStore(defaults: f.defaults, storageKey: "bookmarks"),
            playerPresentation: PlayerPresentation(defaults: f.defaults),
            conversionExecutor: { _, _, _, _, _, _, _, _, _ in
                newJobs += 1
                throw CancellationError()
            })
        let window = NSWindow(contentViewController: root)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 900, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer {
            player.stop()
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        try await f.wait("the restored queue at the saved time") {
            player.hasLoadedAudioQueue && abs(player.positionSeconds - 15) < 1
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let play = try XCTUnwrap(descendants(root.view).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("togglePlayback") })

        play.performClick(nil)
        try await Task.sleep(nanoseconds: 2_000_000_000)

        XCTAssertEqual(newJobs, 0, "Play continues the restored audio instead of starting a new job")
        XCTAssertEqual(player.snapshot?.jobId, later)
        XCTAssertGreaterThan(player.positionSeconds, 14, "The saved time is kept")
    }
#endif

    func testRelaunchNeverTakesTheChapterFromAJobMadeWithOtherOptions() async throws {
        let f = try Fixture(chapters: 3); defer { f.close() }
        try await f.closeTheAppHearingTheReadyChapter(at: 15)
        let later = try f.laterJob(chapters: [1, 2], language: "en")

        let reopened = await f.reopen(lastJobID: later)
        defer { reopened.stop() }

        XCTAssertFalse(reopened.hasLoadedAudioQueue)
    }

    func testRelaunchLoadsNothingWhenNoJobKeepsTheSavedChapter() async throws {
        let f = try Fixture(chapters: 3); defer { f.close() }
        try await f.closeTheAppHearingTheReadyChapter(at: 15)
        let later = try f.laterJob(chapters: [1, 2])
        try FileManager.default.removeItem(at: f.ready[0])

        let reopened = await f.reopen(lastJobID: later)
        defer { reopened.stop() }

        XCTAssertFalse(reopened.hasLoadedAudioQueue)
    }

    func testRelaunchNeverJoinsChaptersAcrossAMissingOne() async throws {
        let f = try Fixture(chapters: 4); defer { f.close() }
        try await f.closeTheAppHearingTheReadyChapter(at: 15)
        let later = try f.laterJob(chapters: [2, 3])

        let reopened = await f.reopen(lastJobID: later)
        defer { reopened.stop() }

        XCTAssertEqual(reopened.snapshot?.playableChapters.map(\.index), [0],
                       "Chapter 1 has no audio: playback must not run from 0 into 2")
    }

    func testListeningWithNothingLeftToSynthesizeRecordsTheJobThatHoldsTheAudio() async throws {
        let f = try Fixture(chapters: 2, ready: 2, loadsManualJob: false); defer { f.close() }
        let other = try f.laterJob(chapters: [1], language: "en")
        f.listen(lastJobID: other)
        try await f.wait("the ready audio") { f.player.services.queue.player?.currentItem != nil }
        XCTAssertNil(f.start)
        XCTAssertEqual(f.recorded, [f.manualJob])
    }

    /// A manual job numbers chapters as the converter does, which need not be the reader's numbering.
    func testAConvertedChapterNumberedUnlikeTheReaderIsSynthesizedAgain() async throws {
        let f = try Fixture(); defer { f.close() }
        let shifted = try Fixture.map([0: 1, 1: 2])
        f.player.playbackClock.audioOutput.converterChapterMap = { _ in shifted }
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 0, "The converter's chapter 0 is not the reader's chapter 0")
    }

    func testAConvertedChapterWithoutAChapterMapIsSynthesizedAgain() async throws {
        let f = try Fixture(); defer { f.close() }
        f.player.playbackClock.audioOutput.converterChapterMap = { _ in nil }
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 0)
    }

    func testAnotherLanguageSynthesizesTheChapterAgain() async throws {
        let f = try Fixture(); defer { f.close() }
        f.listen(language: "en")
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 0)
    }

    func testAJobWithoutRecordedOptionsIsSynthesizedAgain() async throws {
        let f = try Fixture(recordsOptions: false); defer { f.close() }
        f.listen()
        try await f.wait("the job") { f.start != nil }
        XCTAssertEqual(f.start, 0)
    }
}
#endif
