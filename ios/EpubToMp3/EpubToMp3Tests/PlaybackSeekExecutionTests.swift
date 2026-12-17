#if canImport(AVFoundation) && canImport(MediaPlayer)
import AVFoundation
import Foundation
import XCTest
@testable import EpubToMp3

final class PlaybackSeekExecutionTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let clock = PlaybackClock()
        lazy var queue = PlaybackQueueSession(clock: clock)
        var snapshot: JobSnapshot?
        var navigation: PendingPlaybackSeek.PendingNavigation?
        var events: [String] = []
        lazy var execution: PlaybackSeekExecution = PlaybackSeekExecution(queue: queue, segments: PlaybackSegmentSession(),
            chapters: PlaybackChapterSession(), reader: ReaderPlaybackSeek(), navigation: ChapterNavigationDecision(),
            journeys: PlaybackJourneyRecorder(store: LatencyObservationStore()), clock: clock,
            broadcast: PlaybackBroadcast(), navigationChanged: { [weak self] in self?.navigation = $0 },
            actions: .init(snapshot: { [weak self] in self?.snapshot }, segmentMode: { false }, isPlaying: { false },
                seeking: { [weak self] in self?.events.append("seeking:\($0)") },
                pauseTransport: { [weak self] in self?.events.append("pause") },
                cancelAutoplay: { [weak self] in self?.events.append("cancel-autoplay") },
                play: { [weak self] _, _ in self?.events.append("play") },
                resume: { [weak self] in self?.events.append("resume") },
                publish: { [weak self] in self?.events.append("publish") },
                chapterChanged: { [weak self] in self?.events.append("chapter") },
                resolveURL: { _, _, _ in nil }, chapterURLs: { nil }))
    }

    /// #2756: a finished file that starts mid-chapter already holds the requested place.
    @MainActor
    func testListeningFromAPlaceAFinishedFileCoversPlaysItWithoutSynthesizingAgain() async throws {
        let fixture = try FinishedChapter()
        defer { fixture.close() }

        XCTAssertFalse(fixture.listen(ratio: 0.6), "The finished file covers the place: nothing is synthesized again")
        // Seven sentences over 60 s; the seventh of the chapter is the fourth of the file.
        let expected = 3.0 * 60 / 7
        for _ in 0..<100 where abs(fixture.player.positionSeconds - expected) > 1.5 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(fixture.player.positionSeconds, expected, accuracy: 1.5)

        XCTAssertTrue(fixture.listen(ratio: 0.1), "The file starts after this place, so it still has to be synthesized")
    }

    @MainActor
    func testListeningSynthesizesWhenTheNextChapterIsNotReadyYet() throws {
        let fixture = try FinishedChapter(laterChapters: 1)
        defer { fixture.close() }

        XCTAssertTrue(fixture.listen(ratio: 0.6), "A session has to take over to go on to the next chapter")
    }

    @MainActor
    func testListeningSynthesizesWhenTheVoiceChangedSinceTheFileWasMade() throws {
        let fixture = try FinishedChapter()
        defer { fixture.close() }

        XCTAssertTrue(fixture.listen(ratio: 0.6, modelID: "pt_BR-cadu-medium"))
    }

    /// A finished job whose only file holds the fourth of ten equal sentences onwards.
    @MainActor
    private struct FinishedChapter {
        private struct Unused: Error {}
        let id = "reuse-chapter-\(UUID().uuidString)"
        let defaults: UserDefaults
        let audio: URL
        let player: AudioPlayer
        let session: ReaderListeningSession

        init(laterChapters: Int = 0) throws {
            let id = self.id
            defaults = try XCTUnwrap(UserDefaults(suiteName: id))
            audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).wav")
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000 * 60))
            buffer.frameLength = buffer.frameCapacity
            try AVAudioFile(forWriting: audio, settings: format.settings).write(from: buffer)
            let sentences = (0..<10).map { "Sentence number \($0) stays here. " }
            let text = sentences.joined()
            LocalFulltextCache.save(EbookFulltext(jobId: id, bookTitle: "Book", bookAuthor: nil,
                chapters: (0...laterChapters).map { NativeReaderTestHarness.chapter(text, index: $0 + 1) }),
                bookId: id)
            player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                 location: ReaderLocation(defaults: defaults))
            session = ReaderListeningSession(
                player: player, playerPresentation: PlayerPresentation(defaults: defaults),
                conversionExecutor: { _, _, _, _, _, _, _, _, _ in throw Unused() },
                currentBookID: { id }, openBook: { _ in throw Unused() },
                recordConversion: { _, _ in }, reportFailure: { _ in })
            defaults.set(id, forKey: ReaderLocation.Key.readingBook)
            defaults.set(0, forKey: ReaderLocation.Key.readerChapter)
            let snapshot = JobSnapshot(jobId: id, state: "finished", bookTitle: "Book", bookAuthor: nil,
                coverUrl: nil, coverMimeType: nil, engine: "piper", voice: "pt_BR-faber-medium", language: nil,
                progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1,
                chapterProgress: [.init(index: 0, name: "Chapter", status: "completed", downloadUrl: audio.path,
                    chars: text.count, charsProcessed: text.count, progressRatio: 1, durationSeconds: nil,
                    startedAt: nil, completedAt: nil, textOffset: sentences[0].unicodeScalars.count * 3)],
                outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: 0,
                sourceChaptersTotal: 1)
            player.play(snapshot: snapshot, restoreAutoplay: false)
            player.rememberReaderPlaybackAnchor()
        }

        /// Whether listening from `ratio` started a synthesis session.
        func listen(ratio: Double, modelID: String = "pt_BR-faber-medium") -> Bool {
            var options = ConversionOptions()
            options.ttsPreferences = TtsPreferences(primary: .init(engine: "piper", modelID: modelID, voice: nil),
                secondary: nil, allowOnlineFallback: false)
            session.start(book: BookEntity(id: id, title: "Book", bookmark: Data([1]),
                displayFilename: "book.epub", addedAt: Date()), priority: 0, pageRatio: ratio,
                catalog: [(index: 0, title: "Chapter")], conversionOptions: options, presentsFullPlayer: false)
            let synthesizing = session.isListening(to: id)
            session.cancel()
            return synthesizing
        }

        func close() {
            session.cancel()
            player.stop()
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: audio)
        }
    }

    @MainActor
    func testReaderWaitingRequestRetainsIdentityAndCancelsWithoutAutoplay() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"waiting-book","state":"running","chaptersTotal":8,"chaptersCompleted":0}"#.utf8))
        fixture.execution.startFromReaderPage(7, sentenceOffsetRatio: 0.5)
        let request = try XCTUnwrap(fixture.execution.pending.chapter)
        XCTAssertEqual(request.jobID, "waiting-book")
        XCTAssertEqual(request.chapterIndex, 7)
        XCTAssertEqual(request.readerPageRatio, 0.5)
        XCTAssertEqual(fixture.navigation?.requestID, request.id)
        XCTAssertEqual(fixture.events, ["cancel-autoplay", "seeking:false", "seeking:true", "pause", "publish"])
        fixture.execution.pending.chapter?.autoplay = false
        XCTAssertEqual(fixture.navigation?.requestID, request.id, "Pause updates intent without replacing the request")
        fixture.execution.cancel()
        XCTAssertNil(fixture.execution.pending.chapter)
        XCTAssertNil(fixture.navigation)
        XCTAssertEqual(fixture.events.last, "seeking:false")
        XCTAssertFalse(fixture.events.contains("resume"))
    }

    @MainActor
    func testProportionalRequestCannotApplyToAnotherBook() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"current-book","state":"running","chaptersTotal":1,"chaptersCompleted":0}"#.utf8))
        fixture.clock.update(positionSeconds: 2, durationSeconds: 12)
        fixture.execution.pending.proportional = .init(ratio: 0.5, jobID: "obsolete-book", forChapterIndex: 0)
        fixture.execution.applyPendingProportionalSeek()
        XCTAssertEqual(fixture.clock.positionSeconds, 2)
        XCTAssertNil(fixture.execution.pending.proportional)
        XCTAssertTrue(fixture.events.isEmpty)
        fixture.execution.pending.proportional = .init(ratio: 0.25, jobID: "current-book", forChapterIndex: 0)
        fixture.execution.applyPendingProportionalSeek()
        XCTAssertEqual(fixture.clock.positionSeconds, 3)
        XCTAssertNil(fixture.execution.pending.proportional)
        XCTAssertEqual(fixture.events, ["seeking:false", "publish"])
    }

    @MainActor
    func testNonfiniteSeekWithoutQueuePublishesZeroAndCannotResume() {
        let fixture = Fixture()
        fixture.clock.update(positionSeconds: 9)
        fixture.execution.seek(to: .infinity)
        XCTAssertEqual(fixture.clock.positionSeconds, 0)
        XCTAssertEqual(fixture.events, ["seeking:false", "publish"])
        XCTAssertNil(fixture.execution.pending.activeID)
        XCTAssertFalse(fixture.events.contains("resume"))
    }

    @MainActor
    private func seekFixture(results: [Bool], ready: Bool) throws -> (Fixture, calls: () -> Int) {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":1,"chaptersCompleted":1}"#.utf8))
        fixture.queue.mount(AVQueuePlayer())
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var remaining = results
        var count = 0
        fixture.execution.itemReadiness = { ready }
        fixture.execution.seekPerformer = { _, _, completed in
            count += 1
            completed(remaining.isEmpty ? true : remaining.removeFirst(), false)
        }
        return (fixture, { count })
    }

    /// A full-file seek that does not land leaves the item where it was: the clock goes back to the position
    /// before the jump, never to a target nobody reached (the next relative skip or rewind starts from it).
    @MainActor
    func testUnfinishedFullFileSeekReturnsToThePositionBeforeTheJump() throws {
        let (fixture, calls) = try seekFixture(results: [false], ready: false)
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(calls(), 1, "A seek on an item that is not ready is not repeated")
        XCTAssertEqual(fixture.clock.positionSeconds, 5)
        XCTAssertNil(fixture.execution.pending.chapter)
    }

    @MainActor
    func testFinishedFullFileSeekKeepsTheTarget() throws {
        let (fixture, calls) = try seekFixture(results: [true], ready: true)
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(calls(), 1)
        XCTAssertEqual(fixture.clock.positionSeconds, 36)
    }

    /// "Listen from this page" must not be lost to a seek that failed once on a ready item.
    @MainActor
    func testFailedSeekOnAReadyItemIsRepeatedOnce() throws {
        let (fixture, calls) = try seekFixture(results: [false, true], ready: true)
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(calls(), 2)
        XCTAssertEqual(fixture.clock.positionSeconds, 36)
        let (again, againCalls) = try seekFixture(results: [false, false, true], ready: true)
        again.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(againCalls(), 2, "Only one repeat")
        XCTAssertEqual(again.clock.positionSeconds, 5)
    }

    /// AVPlayer can report a finished seek while the item stays near its old time (MAC-SEEK-WHILE-PLAYING-LATE).
    @MainActor
    func testFinishedSeekThatDidNotMoveTheItemIsRepeatedOnce() throws {
        let (fixture, calls) = try seekFixture(results: [true, true], ready: true)
        fixture.execution.itemTime = { calls() == 1 ? 0.096 : 36 }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(calls(), 2, "A finished seek the item never reached must be repeated")
        XCTAssertEqual(fixture.clock.positionSeconds, 36)
    }

    @MainActor
    func testSeekThatNeverMovesTheItemShowsTheRealPositionAndKeepsPlaying() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":1,"chaptersCompleted":1}"#.utf8))
        fixture.queue.mount(AVQueuePlayer())
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var count = 0
        fixture.execution.itemReadiness = { true }
        fixture.execution.itemTime = { 0.096 }
        fixture.execution.afterDelay = { _, work in work() }
        fixture.execution.seekPerformer = { _, _, completed in
            count += 1
            completed(true, true)
        }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(count, 2 + PlaybackSeekExecution.lateRepeatDelays.count, "The repeats are bounded")
        XCTAssertEqual(fixture.clock.positionSeconds, 0.096, accuracy: 0.001)
        XCTAssertTrue(fixture.events.contains("resume"), "A seek made to play must not leave the book paused")
    }

    /// CI job 154604273558: "listen from this page" finished twice near 0 s on a busy Mac and the book then played
    /// from the start of the chapter. The place is sought again once the item has had time to start.
    @MainActor
    func testSeekThatFinishesTwiceWithoutMovingTheItemStillReachesTheChosenPlace() async throws {
        let (fixture, calls) = try seekFixture(results: [], ready: true)
        fixture.execution.itemTime = { calls() < 3 ? 0.046 : 36 }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        let deadline = Date().addingTimeInterval(5)
        while calls() < 3, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(calls(), 3)
        XCTAssertEqual(fixture.clock.positionSeconds, 36)
        XCTAssertEqual(fixture.events.last(where: { $0.hasPrefix("seeking:") }), "seeking:false")
    }

    /// While a repeat waits, a pause clears its intent and a cancelled or newer seek drops it.
    @MainActor
    func testWaitingRepeatFollowsAPauseAndIsDroppedByACancelledSeek() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":1,"chaptersCompleted":1}"#.utf8))
        fixture.queue.mount(AVQueuePlayer())
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var waiting: [@MainActor () -> Void] = []
        var autoplays: [Bool] = []
        fixture.execution.itemReadiness = { true }
        fixture.execution.itemTime = { 0.046 }
        fixture.execution.afterDelay = { _, work in waiting.append(work) }
        fixture.execution.seekPerformer = { _, autoplay, completed in
            autoplays.append(autoplay)
            completed(true, true)
        }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(autoplays.count, 2)
        XCTAssertEqual(waiting.count, 1)
        fixture.execution.pending.autoplay = false
        waiting[0]()
        XCTAssertEqual(autoplays.last, false, "A pause during the wait wins")
        XCTAssertEqual(waiting.count, 2)
        fixture.execution.cancel()
        waiting[1]()
        XCTAssertEqual(autoplays.count, 3, "A cancelled seek is not repeated")
    }

    /// A newer seek wins: the late result of the older one neither repeats it nor moves the position.
    @MainActor
    func testLateResultOfAnOlderSeekIsIgnored() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":1,"chaptersCompleted":1}"#.utf8))
        fixture.queue.mount(AVQueuePlayer())
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var targets: [TimeInterval] = []
        var completions: [(Bool, Bool) -> Void] = []
        fixture.execution.itemReadiness = { true }
        fixture.execution.itemTime = { 0 }
        fixture.execution.seekPerformer = { target, _, completed in
            targets.append(target)
            completions.append(completed)
        }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        fixture.execution.seek(to: 50, advanceAtEnd: false)
        completions[0](true, true)
        XCTAssertEqual(targets, [36, 50])
        XCTAssertEqual(fixture.clock.positionSeconds, 50)
    }

    /// The item can end and the queue advance before the completion runs: the late result belongs to the old
    /// item, so nothing is repeated on the new one and the old target is not published. A pause still wins.
    @MainActor
    func testSeekOvertakenByTheNextItemIsNotRepeatedThere() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":2,"chaptersCompleted":2}"#.utf8))
        let items = (1...2).map {
            AVPlayerItem(url: FileManager.default.temporaryDirectory.appendingPathComponent("overtaken-\($0).wav"))
        }
        let queue = AVQueuePlayer(items: items)
        fixture.queue.mount(queue)
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var targets: [TimeInterval] = []
        var completions: [(Bool, Bool) -> Void] = []
        fixture.execution.itemReadiness = { true }
        fixture.execution.itemTime = { 0 }
        fixture.execution.seekPerformer = { target, _, completed in
            targets.append(target)
            completions.append(completed)
        }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        queue.advanceToNextItem()
        XCTAssertIdentical(queue.currentItem, items[1])
        completions[0](true, false)
        XCTAssertEqual(targets, [36], "No second seek, least of all on the next chapter")
        XCTAssertEqual(fixture.clock.positionSeconds, 0, "The next item's clock rules, not the old target")
        XCTAssertEqual(fixture.events.last(where: { $0.hasPrefix("seeking:") }), "seeking:false")
        XCTAssertFalse(fixture.events.contains("resume"))
    }

    /// The repeat honours the live intent reported by the failed jump (a pause during the jump clears it), not the
    /// autoplay of the original request. The fixture is paused, so the original request is false.
    @MainActor
    func testRepeatUsesTheIntentReportedByTheFailedJump() throws {
        let fixture = Fixture()
        fixture.snapshot = try JSONDecoder().decode(JobSnapshot.self,
            from: Data(#"{"jobId":"book","state":"completed","chaptersTotal":1,"chaptersCompleted":1}"#.utf8))
        fixture.queue.mount(AVQueuePlayer())
        fixture.clock.update(positionSeconds: 5, durationSeconds: 120)
        var autoplays: [Bool] = []
        fixture.execution.itemReadiness = { true }
        fixture.execution.seekPerformer = { _, autoplay, completed in
            autoplays.append(autoplay)
            completed(autoplays.count > 1, autoplay || autoplays.count == 1)
        }
        fixture.execution.seek(to: 36, advanceAtEnd: false)
        XCTAssertEqual(autoplays, [false, true], "Repeat takes shouldResume from the failed jump")
    }
}

/// MAC-SEEK-WHILE-PLAYING-LATE: a chosen place must not be lost to the rewind after a pause.
@MainActor
final class PlaybackChosenPlaceTests: XCTestCase {
    private var player: AudioPlayer!
    private var store: ResumeStore!
    private var defaults: UserDefaults!
    private var suite = ""
    private var audio: URL!

    /// A paused full-file book of 60 s whose chapter is at 36 s and was last heard a minute ago.
    private func pausedBook() async throws {
        suite = "chosen-place-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480_000))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData?[0]).initialize(repeating: 0, count: Int(buffer.frameLength))
        do {
            let file = try AVAudioFile(forWriting: audio, settings: format.settings)
            try file.write(from: buffer)
        }
        let chapter = JobSnapshot.Chapter(index: 0, name: "Chosen place", status: "completed",
            downloadUrl: audio.absoluteString, chars: 1300, charsProcessed: 1300,
            progressRatio: 1, durationSeconds: 60, startedAt: nil, completedAt: nil)
        let snapshot = JobSnapshot(jobId: suite, state: "finished", bookTitle: "Chosen place",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil, language: nil,
            progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1, chapterProgress: [chapter],
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil)
        player = AudioPlayer(resumeStore: store, location: .standard)
        player.play(snapshot: snapshot, restoreAutoplay: false)
        let item = try XCTUnwrap(player.services.queue.player?.currentItem)
        let deadline = Date().addingTimeInterval(30)
        while item.status != .readyToPlay, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(item.status, .readyToPlay)
    }

    private func markHeardAt36() {
        player.playbackClock.update(positionSeconds: 36, durationSeconds: 60)
        store.save(jobId: suite, chapterIndex: 0, position: 36, heard: true,
                   now: Date(timeIntervalSinceNow: -60))
    }

    override func tearDown() async throws {
        player?.stop()
        defaults?.removePersistentDomain(forName: suite)
        if let audio { try? FileManager.default.removeItem(at: audio) }
    }

    func testChosenPlaceIsSoughtExactlyWhenTheSeekResumesPlayback() async throws {
        try await pausedBook()
        markHeardAt36()
        var targets: [TimeInterval] = []
        player.services.seeking.seekPerformer = { target, _, completed in
            targets.append(target)
            if targets.count == 1 { completed(true, true) }
        }
        player.services.seeking.itemTime = { 36 }
        player.services.seeking.seek(to: 0.6 * 60)
        XCTAssertEqual(targets, [36])
        XCTAssertNil(player.services.seeking.pending.chapter, "The seek's own resume must not step back.")
        XCTAssertEqual(player.positionSeconds, 36, accuracy: 0.001)
    }

    func testRewindAfterPauseStartsFromTheSamePositionItWasComputedFrom() async throws {
        try await pausedBook()
        // The item still sits at 0 s while the published position is already 36 s.
        markHeardAt36()
        var targets: [TimeInterval] = []
        player.services.seeking.seekPerformer = { target, _, completed in
            targets.append(target)
            completed(true, false)
        }
        player.services.seeking.itemTime = { 34 }
        player.resume()
        XCTAssertEqual(targets, [34])
        XCTAssertEqual(player.positionSeconds, 34, accuracy: 0.001)
    }
}
#endif
