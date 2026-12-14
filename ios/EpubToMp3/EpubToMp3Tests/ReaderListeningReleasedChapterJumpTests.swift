import AVFoundation
import XCTest
@testable import EpubToMp3

/// Listening may rewind only inside the audible chapter, but choosing an
/// earlier chapter and pressing play must still produce its audio.
@MainActor
final class ReaderListeningReleasedChapterJumpTests: XCTestCase {
    private final class Positions: @unchecked Sendable {
        var requests: [[String: Int]] = []
        var prioritized: [Int] = []
        var windows: [Int] = []
    }
    private typealias Chunk = @Sendable (Int, Int, Data) -> Bool

    @MainActor private final class Harness {
        let suite = "released-jump-\(UUID().uuidString)"
        let defaults: UserDefaults
        let player: AudioPlayer
        let positions = Positions()
        var chunkSinks: [Chunk] = []
        var startChapters: [Int32] = []
        var conversions: [CheckedContinuation<RustConversionCoordinator.Result, Error>] = []
        lazy var session = ReaderListeningSession(player: player,
            playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { [weak self] _, _, start, _, _, _, _, _, chunk in
                guard let self else { throw CancellationError() }
                self.startChapters.append(start)
                if let chunk { self.chunkSinks.append(chunk) }
                return try await withCheckedThrowingContinuation { self.conversions.append($0) }
            }, currentBookID: { "book" }, openBook: { _ in URL(fileURLWithPath: "/unused/book.epub") },
            recordConversion: { _, _ in }, reportFailure: { _ in },
            makePlaybackControl: { [weak self] in
                guard let self else { throw CancellationError() }
                let handle = Unmanaged.passUnretained(positions).toOpaque()
                return ConverterPlaybackControl(rawHandle: handle, free: { _ in }, cancel: { _ in },
                    prioritize: { handle, chapter in
                        Unmanaged<Positions>.fromOpaque(handle!).takeUnretainedValue().prioritized.append(chapter)
                        return true
                    },
                    setWindow: { handle, current, _ in
                        Unmanaged<Positions>.fromOpaque(handle!).takeUnretainedValue().windows.append(current)
                    }, windowContains: { _, _ in true },
                    listeningPosition: { _, _ in true })
            })

        init() throws {
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        }

        func start(chapter: Int) {
            session.observePlayback()
            session.start(book: BookEntity(id: "book", title: "Book", bookmark: Data([1]),
                displayFilename: "book.epub", addedAt: Date()), priority: chapter, pageRatio: 0,
                catalog: (0..<3).map { (index: $0, title: "Chapter \($0)") },
                conversionOptions: ConversionOptions(), presentsFullPlayer: false)
        }

        /// Delivers one chunk exactly as the Rust callback does: from a background thread.
        func deliver(sink: Int, chapter: Int, segment: Int, data: Data) async {
            let chunk = chunkSinks[sink]
            _ = await Task.detached { chunk(chapter, segment, data) }.value
        }

        func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("Timed out waiting for \(what)")
        }

        func finish() {
            session.cancel()
            player.stop()
            conversions.forEach { $0.resume(throwing: CancellationError()) }
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func audio() throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("released-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for frame in 0..<Int(buffer.frameLength) { samples[frame] = Float(sin(Double(frame) * 0.35)) * 0.01 }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return try Data(contentsOf: url)
    }

    func testJumpingBackToAnAlreadyPlayedChapterStillProducesItsAudio() async throws {
        let harness = try Harness()
        defer { harness.finish() }
        let data = try audio()
        harness.start(chapter: 0)
        try await harness.waitUntil("the first job") { !harness.chunkSinks.isEmpty }
        await harness.deliver(sink: 0, chapter: 0, segment: 0, data: data)
        await harness.deliver(sink: 0, chapter: 1, segment: 0, data: data)
        await harness.deliver(sink: 0, chapter: 2, segment: 0, data: data)
        try await harness.waitUntil("queued audio") { harness.player.services.queue.player?.items().count == 3 }
        harness.player.resume()

        // Chapter 0 finishes, the listener is now in chapter 1.
        XCTAssertTrue(harness.player.finishCurrentSegment())
        XCTAssertEqual(harness.player.services.segments.activeIdentity?.chapterIndex, 1)

        // Choose chapter 0 again and play.
        harness.player.previousChapter()
        try await harness.waitUntil("the jump to settle") {
            !harness.player.isSeeking && harness.player.pendingNavigation == nil
                || harness.chunkSinks.count == 2
        }
        if harness.chunkSinks.count == 2 {
            // The stream restarted at the chosen chapter: deliver its audio like the core does.
            XCTAssertEqual(harness.startChapters.last, 0)
            await harness.deliver(sink: 1, chapter: 0, segment: 0, data: data)
        }
        try await harness.waitUntil("chapter 0 audible again") {
            harness.player.currentChapterIndex == 0 && !harness.player.isSeeking
                && harness.player.services.queue.player?.currentItem != nil
        }
        XCTAssertEqual(harness.player.services.segments.activeIdentity?.chapterIndex, 0)
        XCTAssertTrue(harness.player.isPlaying, "Play intent survives the jump")
    }

    /// Forward jump: choosing a later chapter makes it the front of the job and plays it without
    /// waiting for, or loading, the chapters in between.
    func testJumpingForwardPlaysTheChosenChapterWithoutTheChaptersBetween() async throws {
        let harness = try Harness()
        defer { harness.finish() }
        let data = try audio()
        harness.start(chapter: 0)
        try await harness.waitUntil("the first job") { !harness.chunkSinks.isEmpty }
        await harness.deliver(sink: 0, chapter: 0, segment: 0, data: data)
        try await harness.waitUntil("chapter 0 queued") { harness.player.services.queue.player?.items().count == 1 }
        harness.player.resume()

        harness.player.services.seeking.navigateToSegmentChapter(2)
        try await harness.waitUntil("the target to be prioritized") { harness.positions.prioritized.contains(2) }
        XCTAssertEqual(harness.positions.windows.last, 2, "The window moves to the target chapter")
        XCTAssertFalse(harness.positions.prioritized.contains(1), "Chapters between are never requested")

        // The core serves the target first; chapter 1 is never delivered.
        await harness.deliver(sink: harness.chunkSinks.count - 1, chapter: 2, segment: 0, data: data)
        try await harness.waitUntil("chapter 2 audible") {
            harness.player.currentChapterIndex == 2 && !harness.player.isSeeking
        }
        XCTAssertEqual(harness.player.services.segments.activeIdentity?.chapterIndex, 2)
        XCTAssertTrue(harness.player.isPlaying)
    }

    /// "Previous" twice (restart the chapter, then go back one) from the chapter the job started at: the client
    /// asks the running job for the earlier chapter and plays it when the core delivers it.
    func testPreviousTwiceFromTheFirstStreamedChapterPlaysThePreviousOne() async throws {
        let harness = try Harness()
        defer { harness.finish() }
        let data = try audio()
        harness.start(chapter: 1)
        try await harness.waitUntil("the first job") { !harness.chunkSinks.isEmpty }
        for segment in 0..<4 { await harness.deliver(sink: 0, chapter: 1, segment: segment, data: data) }
        try await harness.waitUntil("queued audio") { harness.player.services.queue.player?.items().count == 4 }
        harness.player.resume()
        for _ in 0..<3 { XCTAssertTrue(harness.player.finishCurrentSegment()) }
        // Past the three seconds after which "previous" first restarts the chapter; set, not waited for.
        harness.player.playbackClock.update(positionSeconds: 4)

        harness.player.previousChapter()
        harness.player.previousChapter()

        try await harness.waitUntil("the earlier chapter to be requested") { harness.positions.prioritized.contains(0) }
        await harness.deliver(sink: 0, chapter: 0, segment: 0, data: data)
        try await harness.waitUntil("chapter 0 audible") {
            harness.player.currentChapterIndex == 0 && !harness.player.isSeeking
                && harness.player.services.queue.player?.currentItem != nil
        }
        XCTAssertTrue(harness.player.isPlaying, "Play intent survives the jump")
    }

    /// "Next" pressed while the job has no audio yet must reach the job instead of being dropped.
    func testNextBeforeTheFirstAudioRequestsAndPlaysTheNextChapter() async throws {
        let harness = try Harness()
        defer { harness.finish() }
        let data = try audio()
        harness.start(chapter: 1)
        try await harness.waitUntil("the first job") { !harness.chunkSinks.isEmpty }

        harness.player.nextChapter()

        try await harness.waitUntil("the next chapter to be requested") { harness.positions.prioritized.contains(2) }
        await harness.deliver(sink: harness.chunkSinks.count - 1, chapter: 2, segment: 0, data: data)
        try await harness.waitUntil("chapter 2 audible") {
            harness.player.currentChapterIndex == 2 && !harness.player.isSeeking
                && harness.player.services.queue.player?.currentItem != nil
        }
        XCTAssertTrue(harness.player.isPlaying, "Play intent survives the jump")
    }
}
