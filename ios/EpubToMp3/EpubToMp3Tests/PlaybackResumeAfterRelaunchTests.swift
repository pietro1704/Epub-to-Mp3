import AVFoundation
import Combine
import XCTest
@testable import EpubToMp3

/// RESUME-EXACT-POSITION-ON-REOPEN (Pietro, iPhone 16e, 2026-12-09): after the app was closed, the book
/// reopened paused at the start of its first chapter instead of where the listening stopped.
///
/// Each `launch()` is one run of the app: a new player over the same stored state. `close(_:)` makes the save
/// the terminate and background handlers make (`persistResumePoint(force: true)`) and ends that run. Nothing
/// here plays: every queue stays paused on a generated silent file.
@MainActor
final class PlaybackResumeAfterRelaunchTests: XCTestCase {
    private static let book = "book"
    private static let savedSeconds: TimeInterval = 42
    private static let audioSeconds: Double = 60

    private var defaults: UserDefaults!
    private var suite = ""
    private var audio: URL!
    private var launches: [AudioPlayer] = []
    private var observations: Set<AnyCancellable> = []

    override func setUp() {
        super.setUp()
        suite = "PlaybackResumeAfterRelaunch.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).wav")
        defaults.set(Self.book, forKey: AudioPlayer.currentBookIDDefaultsKey)
        defaults.set(Self.book, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        // The reader shows another chapter than the one being heard: it must not decide where audio reopens.
        defaults.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        // The rewind after a pause has its own tests (PlaybackResumeRewindTests); here the place is exact.
        defaults.set(0, forKey: PlaybackResumeRewind.microRewindKey)
    }

    override func tearDown() {
        launches.forEach { $0.stop() }
        launches = []
        observations = []
        try? FileManager.default.removeItem(at: audio)
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAStreamedListeningReopensAtItsChapterAndTime() async throws {
        // The listening ran as its own job. The relaunch rebuilds the audio kept on disk as another job, with
        // the heard chapter at another position of the queue.
        let listening = launch()
        try await listen(listening, to: snapshot(job: "listening-\(UUID().uuidString)", chapters: [4]),
                         queueIndex: 0, until: Self.savedSeconds)
        close(listening)
        XCTAssertEqual(defaults.object(forKey: AudioPlayer.currentChapterIndexDefaultsKey) as? Int, 4,
                       "Closing the app saves the chapter that was heard.")

        let reopened = launch()
        await reopen(reopened, with: snapshot(job: "embedded-\(Self.book)", chapters: [0, 4]))
        XCTAssertEqual(reopened.snapshot?.jobId, "embedded-\(Self.book)")
        XCTAssertEqual(reopened.currentChapterIndex, 1, "The book reopens on the chapter that was heard.")
        XCTAssertFalse(reopened.isPlaying, "A reopened book waits for Play.")
        let item = try await readyItem(of: reopened)
        await settle(reopened, item: item, near: Self.savedSeconds)
        XCTAssertEqual(item.currentTime().seconds, Self.savedSeconds, accuracy: 1,
                       "The audio reopens at the time the listening stopped, not at the start of the chapter.")
        XCTAssertEqual(reopened.playbackClock.positionSeconds, Self.savedSeconds, accuracy: 1,
                       "The player shows, and Play continues from, the time the listening stopped.")
    }

    func testAChapterWithoutKeptAudioIsNeverReplacedByTheFirstChapter() async throws {
        let listening = launch()
        try await listen(listening, to: snapshot(job: "listening-\(UUID().uuidString)", chapters: [6]),
                         queueIndex: 0, until: Self.savedSeconds)
        close(listening)

        // Only chapters 0 and 4 have audio on disk: the chapter that was heard is not among them.
        let reopened = launch()
        await reopen(reopened, with: snapshot(job: "embedded-\(Self.book)", chapters: [0, 4]))
        let loaded = reopened.snapshot?.playableChapters.dropFirst(reopened.currentChapterIndex).first?.index
        XCTAssertNil(loaded, "Chapter 6 was heard: another chapter must not be loaded in its place.")
        XCTAssertFalse(reopened.hasLoadedAudioQueue, "No audio is loaded while the heard chapter has none on disk.")
        XCTAssertEqual(defaults.object(forKey: AudioPlayer.currentChapterIndexDefaultsKey) as? Int, 6,
                       "The chapter that was heard stays the saved one.")
    }

    func testASaveBeforeTheRestoredSeekLandsKeepsTheSavedPlace() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.savedSeconds)
        close(listening)

        // The app is opened and sent to the background at once: the save runs while the rebuilt queue is still
        // at 0 s, before its seek to the saved time landed.
        let glanced = launch()
        var saved = false
        await reopen(glanced, with: kept) {
            glanced.persistResumePoint(force: true)
            saved = true
        }
        XCTAssertTrue(saved, "The kept audio of the heard chapter is restored.")
        glanced.stop()

        let reopened = launch()
        await reopen(reopened, with: kept)
        XCTAssertEqual(reopened.currentChapterIndex, 1)
        let item = try await readyItem(of: reopened)
        await settle(reopened, item: item, near: Self.savedSeconds)
        XCTAssertEqual(item.currentTime().seconds, Self.savedSeconds, accuracy: 1,
                       "A save made before the restored seek landed must not replace the saved time with 0 s.")
    }

    // MARK: - AUTO-RESUME-PLAYBACK-ON-OPEN-20261209

    /// A book stopped mid-way and reopened with "Resume playback when the app opens" on starts playing by itself,
    /// from the saved time and only after the restored seek landed.
    func testAReopenedBookStartsPlayingFromTheSavedTimeOnceTheSeekLanded() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.savedSeconds)
        close(listening)

        let reopened = launch()
        let asked = AskedLog()
        let started = startedClock(of: reopened)
        await reopen(reopened, with: kept, autoStart: gate(enabled: true, asked: asked))
        try await waitUntilPlaying(reopened)
        XCTAssertEqual(started.times.first ?? -1, Self.savedSeconds, accuracy: 1,
                       "Playback starts at the saved time, never from 0 s.")
        XCTAssertEqual(reopened.currentChapterIndex, 1, "Playback starts in the chapter that was heard.")
        let startAsk = try XCTUnwrap(asked.requests.last { $0.action == "start" }, "the core allowed the start")
        XCTAssertEqual(startAsk.currentSeconds ?? -1, Self.savedSeconds, accuracy: 1,
                       "The start is allowed only once the player holds the saved time.")
        XCTAssertTrue(asked.requests.filter { $0.action == "start" }.allSatisfy { $0.loadedChapter == 4 })
    }

    func testTheSettingOffKeepsTheReopenedBookPaused() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.savedSeconds)
        close(listening)

        let reopened = launch()
        await reopen(reopened, with: kept, autoStart: gate(enabled: false, asked: AskedLog()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(reopened.isPlaying, "With the setting off a reopened book waits for Play.")
    }

    func testABookNeverStartedStaysPausedWhateverTheSetting() async throws {
        // Nothing was listened to: no saved place.
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        try writeSilence()
        let reopened = launch()
        await reopen(reopened, with: kept, autoStart: gate(enabled: true, asked: AskedLog()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(reopened.isPlaying, "A book that was never started does not start by itself.")
    }

    func testAFinishedBookStaysPaused() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.audioSeconds - 0.5)
        close(listening)

        let reopened = launch()
        await reopen(reopened, with: kept, autoStart: gate(enabled: true, asked: AskedLog()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(reopened.isPlaying, "A book heard to its end does not start again by itself.")
    }

    func testAnotherAppPlayingAudioIsInterruptedByTheReopenedBook() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.savedSeconds)
        close(listening)

        let reopened = launch()
        await reopen(reopened, with: kept, autoStart: gate(enabled: true, asked: AskedLog()))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertTrue(reopened.isPlaying, "An automatic start interrupts another app's audio, like a Play tap.")
    }

    func testRecreatingTheSceneDoesNotGrantAnotherColdLaunch() {
        let player = launch()
        XCTAssertTrue(player.claimColdLaunchPlayback())
        XCTAssertFalse(player.claimColdLaunchPlayback())
        XCTAssertTrue(launch().claimColdLaunchPlayback())
    }

    func testColdLaunchWaitsForInitialActivationBeforePlaying() async throws {
        let kept = snapshot(job: "embedded-\(Self.book)", chapters: [0, 4])
        let listening = launch()
        try await listen(listening, to: kept, queueIndex: 1, until: Self.savedSeconds)
        close(listening)

        let reopened = launch()
        var active = false
        var openingGate = gate(enabled: true, asked: AskedLog())
        openingGate.isForeground = { active }
        openingGate.canWaitForForeground = { !active }
        await reopen(reopened, with: kept, autoStart: openingGate)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(reopened.isPlaying)
        active = true
        try await waitUntilPlaying(reopened)
    }

    #if os(iOS)
    func testBackgroundAudioInterruptionResumesOnlyOnceAndOnlyWhenEnabled() {
        let session = launch().services.system
        let began = AVAudioSession.InterruptionType.began.rawValue
        let ended = AVAudioSession.InterruptionType.ended.rawValue
        let shouldResume = AVAudioSession.InterruptionOptions.shouldResume.rawValue
        XCTAssertEqual(session.interruptionAction(typeRaw: began, optionRaw: 0,
                                                  isPlaying: false, isForeground: false), .none)
        XCTAssertFalse(session.consumeForegroundInterruption(enabled: true),
                       "An already paused book never becomes an interrupted book.")

        XCTAssertEqual(session.interruptionAction(typeRaw: began, optionRaw: 0,
                                                  isPlaying: true, isForeground: false), .pause)
        XCTAssertEqual(session.interruptionAction(typeRaw: ended, optionRaw: shouldResume,
                                                  isPlaying: false, isForeground: false), .none)
        XCTAssertFalse(session.consumeForegroundInterruption(enabled: false))
        XCTAssertFalse(session.consumeForegroundInterruption(enabled: true))

        XCTAssertEqual(session.interruptionAction(typeRaw: began, optionRaw: 0,
                                                  isPlaying: true, isForeground: true), .pause)
        session.deferInterruptedPlaybackUntilForeground()
        XCTAssertTrue(session.consumeForegroundInterruption(enabled: true))
        XCTAssertFalse(session.consumeForegroundInterruption(enabled: true))

        XCTAssertEqual(session.interruptionAction(typeRaw: began, optionRaw: 0,
                                                  isPlaying: true, isForeground: false), .pause)
        session.clearInterruptedPlayback()
        XCTAssertFalse(session.consumeForegroundInterruption(enabled: true),
                       "Manual pause or playback replacement cancels the pending return.")
    }
    #endif

    func testTheSettingIsOnByDefault() {
        let fresh = UserDefaults(suiteName: "\(suite).fresh")!
        defer { fresh.removePersistentDomain(forName: "\(suite).fresh") }
        let settings = AppSettings(defaults: fresh)
        XCTAssertTrue(settings.resumePlaybackOnOpen, "Resume playback when the app opens is on until the user turns it off.")
        XCTAssertNil(settings.resumePlaybackOnOpenStored, "Nothing is stored before the user chooses.")
        XCTAssertFalse(settings.resumePlaybackAfterInterruption)
        settings.resumePlaybackAfterInterruption = true
        XCTAssertTrue(AppSettings(defaults: fresh).resumePlaybackAfterInterruption)
        settings.resumePlaybackOnOpen = false
        XCTAssertFalse(AppSettings(defaults: fresh).resumePlaybackOnOpen, "The choice persists.")
    }

    /// Every question put to converter-core, in order.
    private final class AskedLog {
        struct Ask { let action: String; let currentSeconds: Double?; let loadedChapter: Int? }
        var requests: [Ask] = []
    }

    /// The clock time of the player each time it starts playing.
    private final class StartedClock { var times: [TimeInterval] = [] }

    private func startedClock(of player: AudioPlayer) -> StartedClock {
        let clock = StartedClock()
        player.$isPlaying.removeDuplicates().sink { [weak player] playing in
            if playing, let player { clock.times.append(player.playbackClock.positionSeconds) }
        }.store(in: &observations)
        return clock
    }

    private func gate(enabled: Bool?, asked: AskedLog) -> PlaybackAutoStart.Gate {
        var gate = PlaybackAutoStart.Gate(enabled: enabled)
        gate.isForeground = { true }
        gate.pollNanoseconds = 50_000_000
        gate.maxPolls = 100
        gate.call = { data in
            let reply = try PlaybackAutoStart.embeddedCall(data)
            let request = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let answer = try JSONSerialization.jsonObject(with: reply) as? [String: Any]
            asked.requests.append(.init(
                action: answer?["action"] as? String ?? "", currentSeconds: request?["currentSeconds"] as? Double,
                loadedChapter: request?["loadedChapterIndex"] as? Int))
            return reply
        }
        return gate
    }

    private func waitUntilPlaying(_ player: AudioPlayer) async throws {
        for _ in 0..<100 where !player.isPlaying { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(player.isPlaying, "The reopened book started playing by itself.")
    }

    // MARK: - One run of the app

    private func launch() -> AudioPlayer {
        let player = AudioPlayer(
            resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
            location: ReaderLocation(defaults: defaults))
        launches.append(player)
        return player
    }

    /// Loads `snapshot` paused and moves to `seconds` through the app's own seek.
    private func listen(_ player: AudioPlayer, to snapshot: JobSnapshot, queueIndex: Int,
                        until seconds: TimeInterval) async throws {
        try writeSilence()
        player.play(snapshot: snapshot, startingAt: queueIndex)
        let item = try await readyItem(of: player)
        player.seek(to: seconds)
        await settle(player, item: item, near: seconds)
        XCTAssertEqual(item.currentTime().seconds, seconds, accuracy: 1, "the fixture seek must reach the item")
        XCTAssertEqual(player.playbackClock.positionSeconds, seconds, accuracy: 1, "the player must know the time")
    }

    /// The app is closed: the terminate and background handlers save, then the process is gone.
    private func close(_ player: AudioPlayer) {
        player.persistResumePoint(force: true)
        player.stop()
    }

    /// The relaunch restoration, with `snapshot` as the audio found on disk. Returns after it decided.
    private func reopen(_ player: AudioPlayer, with snapshot: JobSnapshot,
                        autoStart: PlaybackAutoStart.Gate? = nil,
                        onRestored: @escaping @MainActor () -> Void = {}) async {
        let read = expectation(description: "the audio on disk was read")
        PlaybackRelaunchRestoration.restore(
            bookID: Self.book, player: player, owner: self,
            isListeningActive: { false },
            autoStart: autoStart,
            loadSnapshot: {
                read.fulfill()
                return snapshot
            },
            onRestored: onRestored)
        await fulfillment(of: [read], timeout: 5)
        // The restoration applies its decision in the main-actor turn that read the snapshot.
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func readyItem(of player: AudioPlayer) async throws -> AVPlayerItem {
        let item = try XCTUnwrap(player.services.queue.player?.currentItem, "the queue holds no audio")
        for _ in 0..<200 where item.status == .unknown {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard item.status == .readyToPlay else {
            XCTFail("The fixture audio did not load: \(String(describing: item.error))")
            throw CancellationError()
        }
        return item
    }

    /// Waits, up to 5 s, until the item and the player's clock are within 1 s of `seconds`.
    private func settle(_ player: AudioPlayer, item: AVPlayerItem, near seconds: TimeInterval) async {
        for _ in 0..<100 where abs(item.currentTime().seconds - seconds) > 1
            || abs(player.playbackClock.positionSeconds - seconds) > 1 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func writeSilence() throws {
        guard !FileManager.default.fileExists(atPath: audio.path) else { return }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let frames = AVAudioFrameCount(Self.audioSeconds * 8_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) { samples[frame] = 0 }
        let file = try AVAudioFile(forWriting: audio, settings: format.settings)
        try file.write(from: buffer)
    }

    private func snapshot(job: String, chapters: [Int]) -> JobSnapshot {
        let progress = chapters.map { index in
            JobSnapshot.Chapter(
                index: index, name: "Chapter \(index)", status: "completed",
                downloadUrl: audio.absoluteString, chars: 100, charsProcessed: 100,
                progressRatio: 1, durationSeconds: Self.audioSeconds, startedAt: 1, completedAt: 2, textOffset: 0)
        }
        return JobSnapshot(
            jobId: job, state: "finished", bookTitle: "Resume fixture", bookAuthor: "Fixture",
            coverUrl: nil, coverMimeType: nil, engine: "piper", voice: "faber", language: "pt-BR",
            progressPercent: 100, chaptersTotal: progress.count, chaptersCompleted: progress.count,
            chapterProgress: progress, outputs: nil, logUrl: nil, error: nil, lastActivityAt: 2,
            chapterIndexBase: 0, sourceChaptersTotal: 8)
    }
}
