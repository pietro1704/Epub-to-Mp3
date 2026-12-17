#if canImport(AVFoundation) && canImport(MediaPlayer)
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

    func testNextAndPreviousChapterMoveBetweenReadyChapters() async throws {
        try await streamedReadyChapters()
        try await seek(to: 12)

        player.nextChapter()
        try await waitUntil("chapter 1") { !player.isSeeking && player.currentChapterIndex == 1 }
        XCTAssertEqual(player.positionSeconds, 0, accuracy: 0.5)

        player.previousChapter()
        try await waitUntil("chapter 0") { !player.isSeeking && player.currentChapterIndex == 0 }
        XCTAssertEqual(player.positionSeconds, 0, accuracy: 0.5)
        try await seek(to: 12)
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
#endif
