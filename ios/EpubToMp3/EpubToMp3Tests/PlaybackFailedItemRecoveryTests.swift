#if canImport(AVFoundation) && canImport(MediaPlayer)
import AVFoundation
import XCTest
@testable import EpubToMp3

/// IOS-PLAYBACK-FAILED-ITEM-RECOVERY-20261201: AVQueuePlayer drops a queue item it cannot load (a corrupt
/// segment file) without any signal, so the listener hears nothing and is never told why.
final class PlaybackFailedItemRecoveryTests: XCTestCase {
    @MainActor
    func testACorruptSegmentIsReportedAndDoesNotLeaveThePlayerClaimingPlayback() async throws {
        let player = AudioPlayer()
        defer { player.stop() }
        _ = await player.enqueueSegmentAsync(data: Data(repeating: 0, count: 256), chapterIndex: 0, segmentIndex: 0)
        for _ in 0..<100 where player.lastError == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        XCTAssertEqual(player.lastError, .itemFailed, "the user must see why the audio does not play")
        XCTAssertFalse(player.isPlaying, "a failed last item must not leave the player claiming playback")
    }
}
#endif
