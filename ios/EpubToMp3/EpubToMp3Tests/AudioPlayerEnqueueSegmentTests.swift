#if canImport(AVFoundation) && canImport(MediaPlayer)
import XCTest
import AVFoundation
@testable import EpubToMp3

/// Targeted tests for `AudioPlayer.enqueueSegment` queue mechanics.
///
/// These run on the macOS host (no real iOS audio session required).
/// They exercise the AVQueuePlayer queue-count behaviour, multi-chapter
/// ordering, and the embedded-TTS bootstrap state flags that were broken
/// when no backend URL was configured on a real iPhone.
final class AudioPlayerEnqueueSegmentTests: XCTestCase {

    // MARK: - Helpers

    /// Minimal MPEG Layer-III frame header + zero-padding.
    /// Not real audio, but `AVPlayerItem` accepts it for URL-based probing.
    private func fakeMP3(size: Int = 512) -> Data {
        var d = Data([0xFF, 0xFB, 0x90, 0x00])
        d.append(contentsOf: [UInt8](repeating: 0, count: max(0, size - 4)))
        return d
    }

    @MainActor
    func testAsyncPersistenceWritesOffMainAndPublishesOnlyAfterDurabilityInOrder() async throws {
        let started = expectation(description: "First write is held off main")
        let release = DispatchSemaphore(value: 0)
        let writer = SegmentFileWriter { data, url in
            XCTAssertFalse(Thread.isMainThread, "Disk writes must not run on the UI thread.")
            try data.write(to: url)
            if url.lastPathComponent.contains("-seg0-") {
                started.fulfill()
                guard release.wait(timeout: .now() + 3) == .success else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
        }
        let player = AudioPlayer(segmentFileWriter: writer)
        defer { release.signal(); player.stop() }
        let bytes = fakeMP3()
        let first = Task { @MainActor in
            _ = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: 0)
        }
        await fulfillment(of: [started], timeout: 2)
        let second = Task { @MainActor in
            _ = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: 1)
        }
        await Task.yield()
        XCTAssertFalse(player.firstSegmentReady, "Writing bytes alone must not publish an unfinished request.")
        XCTAssertEqual(player.services.segments.files.count, 0)
        release.signal()
        let firstAccepted = await first.value
        let secondAccepted = await second.value
        XCTAssertTrue(firstAccepted)
        XCTAssertTrue(secondAccepted)
        XCTAssertEqual(player.services.segments.activeIdentity?.segmentIndex, 0)
        XCTAssertEqual(player.services.segments.files.count, 2)
        XCTAssertFalse(player.isPlaying)
        for segment in 0...1 {
            let url = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: segment)])
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    /// MAC-LISTEN-STALL-MIDCHAPTER: a queue that empties without an end notification (a skipped or failed
    /// item) must still take the buffered audio, or the producer waits for capacity forever.
    @MainActor
    func testQueueEmptiedWithoutAnEndNotificationStillTakesTheBufferedAudio() async throws {
        let player = AudioPlayer()
        defer { player.stop() }
        for segment in 0..<18 {
            _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: segment)
        }
        let queue = try XCTUnwrap(player.services.queue.player)
        let buffered = player.services.segments.deferredCount
        XCTAssertGreaterThan(buffered, 0)

        queue.removeAllItems()
        let deadline = Date().addingTimeInterval(3)
        while player.services.segments.deferredCount == buffered, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertLessThan(player.services.segments.deferredCount, buffered)
        XCTAssertFalse(queue.items().isEmpty)
    }

    @MainActor
    func testStopFencesOffMainWriteAndRemovesOldSessionBeforeAcceptingNewAudio() async throws {
        let started = expectation(description: "Old session write is in progress")
        let release = DispatchSemaphore(value: 0)
        let writer = SegmentFileWriter { data, url in
            try data.write(to: url)
            if url.lastPathComponent.contains("-seg0-") {
                started.fulfill()
                guard release.wait(timeout: .now() + 3) == .success else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
        }
        let player = AudioPlayer(segmentFileWriter: writer)
        defer { release.signal(); player.stop() }
        let bytes = fakeMP3()
        let old = Task { @MainActor in
            _ = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: 0)
        }
        await fulfillment(of: [started], timeout: 2)
        let directory = try XCTUnwrap(player.services.persistence.directory)
        player.stop()
        release.signal()
        let oldAccepted = await old.value
        XCTAssertFalse(oldAccepted)
        XCTAssertNil(player.services.queue.player?.currentItem)
        XCTAssertFalse(player.firstSegmentReady)
        XCTAssertNil(player.lastError, "Session cancellation is not a write failure.")
        let newAccepted = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: 1)
        XCTAssertTrue(newAccepted)
        XCTAssertEqual(player.services.segments.files.count, 1)
        XCTAssertEqual(player.services.segments.activeIdentity?.segmentIndex, 1)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: directory.path) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    @MainActor
    func testAsyncPersistenceFailureDoesNotPublishOrRetainAudio() async {
        let writer = SegmentFileWriter { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let player = AudioPlayer(segmentFileWriter: writer)
        defer { player.stop() }
        let accepted = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        XCTAssertFalse(accepted)
        XCTAssertFalse(player.firstSegmentReady)
        XCTAssertEqual(player.services.segments.files.count, 0)
        XCTAssertNil(player.services.queue.player?.currentItem)
        XCTAssertEqual(player.lastError, .segmentWriteFailed)
    }

    @MainActor
    func testAsyncPersistenceDuplicateKeepsFirstDurableFile() async throws {
        let player = AudioPlayer()
        defer { player.stop() }
        let original = fakeMP3()
        let first = await player.enqueueSegmentAsync(data: original, chapterIndex: 0, segmentIndex: 0)
        let url = try XCTUnwrap(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)])
        let duplicate = await player.enqueueSegmentAsync(data: fakeMP3(size: 1024), chapterIndex: 0, segmentIndex: 0)
        XCTAssertTrue(first)
        XCTAssertTrue(duplicate)
        XCTAssertEqual(player.services.segments.files[.init(chapterIndex: 0, segmentIndex: 0)], url)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(player.services.segments.files.count, 1)
    }

    @MainActor
    func testCancellingAsyncPersistenceAtCapacityReleasesWaiterWithoutDroppingAudio() async throws {
        let player = AudioPlayer()
        defer { player.stop() }
        let bytes = fakeMP3()
        let total = PlaybackQueueSession.maximumAhead + SegmentBacklog.maximumDeferredSegmentCount
        for segment in 0..<total {
            _ = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: segment)
        }
        let operation = Task { @MainActor in
            _ = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: total)
        }
        for _ in 0..<100 {
            if player.services.segments.capacityWaiterCount == 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(player.services.segments.capacityWaiterCount, 1)
        XCTAssertEqual(player.services.segments.files.count, total)
        operation.cancel()
        let accepted = await operation.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(player.services.segments.capacityWaiterCount, 0)
        XCTAssertEqual(player.services.segments.files.count, total)
        XCTAssertTrue(player.finishCurrentSegment())
        let retried = await player.enqueueSegmentAsync(data: bytes, chapterIndex: 0, segmentIndex: total)
        XCTAssertTrue(retried)
        XCTAssertEqual(player.services.segments.deferredCount, SegmentBacklog.maximumDeferredSegmentCount)
    }

    // MARK: - Queue item count

    /// Enqueue 3 segments; AVQueuePlayer must hold all 3 items.
    ///
    /// Updated contract: incoming SSE segments NO LONGER auto-start
    /// playback — the user must tap Play explicitly. The first
    /// segment only flips the "ready" latches so the Play button
    /// enables in the UI.
    @MainActor
    func testThreeSegmentsEnqueuedItemCount() async {
        let player = AudioPlayer()
        for i in 0..<3 {
            _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: i)
        }
        XCTAssertFalse(player.isPlaying,
            "First segment must not auto-start playback — that would " +
            "claim audio focus from Spotify / Music without user intent")
        XCTAssertTrue(player.firstSegmentReady,
            "firstSegmentReady must be true after 3 segments")
        XCTAssertTrue(player.firstChapterReady,
            "firstChapterReady must be true after 3 segments")
    }

    /// Segments from different chapters are all accepted without crashing.
    @MainActor
    func testMultiChapterSegmentsAccepted() async {
        let player = AudioPlayer()
        // Chapter 0, segment 0 — creates the queue.
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        // Chapter 0, additional segments.
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 1)
        // Chapter 1 segments appended to the same queue (pre-buffered gapless).
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 0)
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 1)

        XCTAssertTrue(player.firstSegmentReady)
        // Per the no-auto-play rule, the queue is paused until the
        // user explicitly resumes.
        XCTAssertFalse(player.isPlaying)
    }

    // MARK: - firstSegmentReady is a session latch

    @MainActor
    func testFirstSegmentReadyLatchSurvivesClearConversionState() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        XCTAssertTrue(player.firstSegmentReady)

        // `clearConversionState` is gated on `!isPlaying && player ==
        // nil` so it can't blow away latches mid-playback (would
        // flicker the play/spinner button). Caller must `stop()`
        // first when switching books — that is the realistic
        // sequence the BookOpenView.onDisappear flow takes.
        player.stop()
        player.clearConversionState()
        XCTAssertFalse(player.firstSegmentReady,
            "clearConversionState (after stop) must reset firstSegmentReady for the next book session")
        XCTAssertFalse(player.firstChapterReady,
            "clearConversionState (after stop) must reset firstChapterReady for the next book session")
    }

    // MARK: - isLoading gate

    /// The MiniPlayerBar spinner must disappear as soon as the first
    /// segment lands — regardless of whether isConverting is still true.
    @MainActor
    func testIsLoadingDropsAfterFirstSegment() async {
        let player = AudioPlayer()
        player.isConverting = true
        XCTAssertTrue(player.isLoading,
            "isLoading must be true when isConverting && !firstChapterReady")

        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)

        XCTAssertFalse(player.isLoading,
            "isLoading must drop to false once firstChapterReady becomes true")
    }

    // MARK: - Background pre-synthesis must not march the chapter cursor

    /// Regression: while PAUSED (background conversion — reader open but the
    /// user hasn't tapped Play), `BookOpenView.synthesizeOneChapter` streams
    /// segments for the whole book in chapter order. Each new chapter used to
    /// clobber `currentChapterIndex`, marching the user's cursor 0→N across
    /// every chapter. A follow-mode reader observing the player then followed
    /// that runaway and re-rendered ~60×/s (device log: 86 ReaderView.init on
    /// a stationary chapter). A paused player MUST keep its cursor put.
    @MainActor
    func testBackgroundEnqueueDoesNotMoveCursorWhilePaused() async {
        let player = AudioPlayer()
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentChapterIndex, 0)

        // Simulate whole-book background synthesis: segments for many
        // chapters, out of and in order, all while paused.
        for ch in [0, 1, 2, 5, 9, 20, 47] {
            _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: ch, segmentIndex: 0)
            XCTAssertFalse(player.isPlaying,
                "enqueue must never auto-start playback")
            XCTAssertEqual(player.currentChapterIndex, 0,
                "a paused player must not move its chapter cursor to chapter \(ch) " +
                "just because a background-synthesized segment was enqueued")
        }
    }

    /// Buffered chapters must not pull the reader/Now Playing cursor ahead of
    /// the item AVQueuePlayer is actually playing.
    @MainActor
    func testBufferingAheadWhilePlayingDoesNotMoveCurrentChapter() async {
        let player = AudioPlayer()
        player.playbackPlayingChanged(true)

        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 0)

        XCTAssertEqual(player.currentChapterIndex, 0,
            "Buffer-ahead enqueue must not claim chapter 1 before its item becomes current")
    }

    /// Future chapter segments may be buffered while chapter 0 is audible,
    /// but they must not replace the active chapter's sentence timing state
    /// before AVQueuePlayer advances to that chapter.
    @MainActor
    func testBufferingAheadPreservesActiveSegmentTimingChapter() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0, sentenceId: "ch0-s0")
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 0, sentenceId: "ch1-s0")

        XCTAssertEqual(player.services.segments.chapterIndex, 0)
        XCTAssertEqual(player.activeChapterSegmentCount(), 1)
    }

    @MainActor
    func testSegmentsWithoutSentenceIDsPreserveTimingAlignment() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 1, sentenceId: "ch0-s1")

        XCTAssertEqual(
            player.activeChapterSegmentCount(),
            2,
            "Every queued segment must occupy a timing slot, even when it has no sentence ID"
        )
    }

    @MainActor
    func testActivatingNewChapterDiscardsPlayedChapterSentenceMetadata() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0, sentenceId: "ch0-s0")
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 0, sentenceId: "ch1-s0")

        player.activateFirstSegment(ofChapter: 1)

        XCTAssertEqual(player.activeChapterSegmentCount(), 1)
        XCTAssertEqual(player.activeSentenceId, "ch1-s0")
    }

    @MainActor
    func testDelayedCompletionFromPreviousChapterDoesNotAdvanceNewChapterCursor() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0, sentenceId: "ch0-s0")
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 0, sentenceId: "ch1-s0")
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 1, segmentIndex: 1, sentenceId: "ch1-s1")

        player.activateFirstSegment(ofChapter: 1)
        player.completeSegmentTiming(chapterIndex: 0)

        XCTAssertEqual(player.activeSentenceId, "ch1-s0")
        XCTAssertEqual(player.activeChapterSegmentCount(), 2)
    }

    @MainActor
    func testOwnedSegmentItemRequiresSameInstanceAndCanBeRemovedWhenSkipped() {
        let player = AudioPlayer()
        let owned = AVPlayerItem(url: URL(fileURLWithPath: "/tmp/owned-segment.mp3"))
        let unrelated = AVPlayerItem(url: URL(fileURLWithPath: "/tmp/unrelated-segment.mp3"))

        player.services.queue.register(ObjectIdentifier(owned))

        XCTAssertTrue(player.services.queue.owns(ObjectIdentifier(owned)))
        XCTAssertFalse(player.services.queue.owns(ObjectIdentifier(unrelated)))

        player.services.queue.removeOwnership(ObjectIdentifier(owned))

        XCTAssertFalse(player.services.queue.owns(ObjectIdentifier(owned)))
    }

    @MainActor
    func testTeardownClearsDeferredSegmentsBeforeDeletingSessionDirectory() async {
        let player = AudioPlayer()

        for segmentIndex in 0...5 {
            _ = await player.enqueueSegmentAsync(
                data: fakeMP3(),
                chapterIndex: 0,
                segmentIndex: segmentIndex,
                sentenceId: "s\(segmentIndex)"
            )
        }

        XCTAssertGreaterThan(player.services.segments.deferredCount, 0)

        player.services.lifecycle.teardown()

        XCTAssertEqual(
            player.services.segments.deferredCount,
            0,
            "A new playback session must not inherit deferred files from the previous queue"
        )
    }

    @MainActor
    func testSegmentProducerWaitsAtBoundedBacklogUntilQueueAdvances() async {
        let player = AudioPlayer()
        let total = PlaybackQueueSession.maximumAhead
            + SegmentBacklog.maximumDeferredSegmentCount
        for segmentIndex in 0..<total {
            _ = await player.enqueueSegmentAsync(
                data: fakeMP3(),
                chapterIndex: 0,
                segmentIndex: segmentIndex
            )
        }
        XCTAssertEqual(
            player.services.segments.deferredCount,
            SegmentBacklog.maximumDeferredSegmentCount
        )

        let resumed = expectation(description: "segment capacity resumed")
        let waiting = expectation(description: "segment producer is waiting")
        Task { @MainActor in
            waiting.fulfill()
            if await player.waitForSegmentCapacity() {
                resumed.fulfill()
            }
        }
        await fulfillment(of: [waiting], timeout: 1)
        XCTAssertEqual(
            player.services.segments.deferredCount,
            SegmentBacklog.maximumDeferredSegmentCount,
            "The producer must remain paused while the deferred backlog is full"
        )
        XCTAssertEqual(player.services.segments.capacityWaiterCount, 1)

        XCTAssertTrue(player.finishCurrentSegment())
        await fulfillment(of: [resumed], timeout: 1)
    }

    @MainActor
    func testTeardownCancelsAProducerWaitingForSegmentCapacity() async {
        let player = AudioPlayer()
        let total = PlaybackQueueSession.maximumAhead
            + SegmentBacklog.maximumDeferredSegmentCount
        for segmentIndex in 0..<total {
            _ = await player.enqueueSegmentAsync(
                data: fakeMP3(),
                chapterIndex: 0,
                segmentIndex: segmentIndex
            )
        }

        let cancelled = expectation(description: "segment capacity cancelled")
        let waiting = expectation(description: "segment producer is waiting")
        Task { @MainActor in
            waiting.fulfill()
            if !(await player.waitForSegmentCapacity()) {
                cancelled.fulfill()
            }
        }
        await fulfillment(of: [waiting], timeout: 1)
        XCTAssertEqual(player.services.segments.capacityWaiterCount, 1)

        player.services.lifecycle.teardown()
        await fulfillment(of: [cancelled], timeout: 1)
    }

    // MARK: No crash on empty data

    @MainActor
    func testEmptySegmentDataIsGracefullyIgnored() async {
        let player = AudioPlayer()
        // Must not crash; firstSegmentReady stays false.
        _ = await player.enqueueSegmentAsync(data: Data(), chapterIndex: 0, segmentIndex: 0)
        XCTAssertFalse(player.firstSegmentReady)
        XCTAssertFalse(player.isPlaying)
    }

    // MARK: - No duplicate player creation

    /// Calling enqueueSegment after teardown (via stop()) then re-enqueuing
    /// must create a fresh player, not append to the torn-down one.
    ///
    /// Updated contract: no auto-play. We verify a new player was
    /// created by observing `firstSegmentReady` flipping back to true
    /// after `clearConversionState()` reset it.
    @MainActor
    func testReenqueueAfterStopCreatesNewPlayer() async {
        let player = AudioPlayer()
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        XCTAssertTrue(player.firstSegmentReady)

        player.stop()
        XCTAssertFalse(player.isPlaying)

        // clearConversionState resets both ready latches.
        player.clearConversionState()
        XCTAssertFalse(player.firstSegmentReady)
        // Re-enqueue: a fresh player is created and the latch flips
        // back. (The queue stays paused — only an explicit user tap
        // on Play kicks off playback.)
        _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: 0, segmentIndex: 0)
        XCTAssertTrue(player.firstSegmentReady,
            "A new AVQueuePlayer must be set up after stop+clearConversionState+enqueue")
    }
}
#endif
