#if canImport(AVFoundation) && canImport(MediaPlayer)
import XCTest
import AVFoundation

@testable import EpubToMp3

/// Played streamed audio is bounded: once the listener is in chapter N, the
/// temp files, durations and AVPlayerItems of chapters before N are released,
/// while the audible chapter stays fully seekable.
extension AudioPlayerStreamingTests {
    @MainActor
    private func streamedPlayer(chapters: [Int: Int]) async -> AudioPlayer {
        let player = AudioPlayer()
        for chapter in chapters.keys.sorted() {
            for segment in 0..<(chapters[chapter] ?? 0) {
                _ = await player.enqueueSegmentAsync(data: fakeMP3(), chapterIndex: chapter, segmentIndex: segment)
            }
        }
        return player
    }

    @MainActor
    func waitForRemoval(of urls: [URL], timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if urls.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    @MainActor
    func testPlayedChapterFilesAreReleasedWhileTheAudibleChapterStaysSeekable() async {
        let player = await streamedPlayer(chapters: [0: 2, 1: 2, 2: 1])
        let segments = player.services.segments
        let chapterZero = (0..<2).compactMap { segments.files[.init(chapterIndex: 0, segmentIndex: $0)] }
        let chapterOne = (0..<2).compactMap { segments.files[.init(chapterIndex: 1, segmentIndex: $0)] }
        XCTAssertEqual(chapterZero.count, 2)
        XCTAssertEqual(chapterOne.count, 2)
        segments.recordDuration(1, identity: .init(chapterIndex: 0, segmentIndex: 0))

        // Advance into chapter 1: chapter 0 is behind the listener.
        XCTAssertTrue(player.finishCurrentSegment())
        XCTAssertTrue(player.finishCurrentSegment())
        XCTAssertEqual(player.services.segments.activeIdentity?.chapterIndex, 1)

        XCTAssertTrue(segments.files.keys.allSatisfy { $0.chapterIndex >= 1 },
            "Chapter 0 files are released once chapter 1 is audible: \(segments.files.keys.sorted())")
        XCTAssertTrue(segments.durations.keys.allSatisfy { $0.chapterIndex >= 1 })
        XCTAssertTrue(segments.sentenceIDs.keys.allSatisfy { $0.chapterIndex >= 1 })
        let removed = await waitForRemoval(of: chapterZero)
        XCTAssertTrue(removed, "The played chapter's temp MP3s are deleted through the persistence writer")
        XCTAssertEqual(chapterOne.filter { FileManager.default.fileExists(atPath: $0.path) }.count, 2,
            "The audible chapter keeps its audio so seek-back works")
        XCTAssertNotNil(segments.files[.init(chapterIndex: 2, segmentIndex: 0)],
            "Audio that has not played yet is never discarded")

        // Advance into chapter 2: chapter 1 is released in turn.
        XCTAssertTrue(player.finishCurrentSegment())
        XCTAssertTrue(player.finishCurrentSegment())
        XCTAssertEqual(player.services.segments.activeIdentity?.chapterIndex, 2)
        XCTAssertEqual(Set(segments.files.keys.map(\.chapterIndex)), [2])
        let removedOne = await waitForRemoval(of: chapterOne)
        XCTAssertTrue(removedOne)
    }

    @MainActor
    func testPlayedAVPlayerItemsAreNotRetainedAfterTheQueueAdvancesPastThem() async throws {
        let player = await streamedPlayer(chapters: [0: 4])
        let queue = try XCTUnwrap(player.services.queue.player)
        var played: [WeakItem] = queue.items().prefix(3).map(WeakItem.init)
        XCTAssertEqual(played.count, 3)
        for _ in 0..<3 {
            XCTAssertTrue(player.finishCurrentSegment())
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        autoreleasepool { played = played.filter { $0.item != nil } }
        XCTAssertTrue(played.isEmpty,
            "\(played.count) played AVPlayerItem(s) are still retained (failure sinks outlive their item)")
    }

    private struct WeakItem { weak var item: AVPlayerItem?; init(_ item: AVPlayerItem) { self.item = item } }
}
#endif
