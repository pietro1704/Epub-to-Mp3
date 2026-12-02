#if canImport(AVFoundation) && canImport(MediaPlayer)
import AVFoundation
import XCTest
@testable import EpubToMp3

/// IOS-PLAYBACK-FAILED-ITEM-RECOVERY-20261201: a queue item AVFoundation marks failed (a corrupt or missing
/// segment file) never plays. Pressing play must say so and stop claiming playback, not silently do nothing.
final class PlaybackFailedItemRecoveryTests: XCTestCase {
    @MainActor
    func testPlayOnAFailedQueueItemReportsTheFailureAndDoesNotClaimPlayback() async throws {
        let player = AudioPlayer()
        defer { player.stop() }
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-segment-\(UUID().uuidString).mp3")
        let item = AVPlayerItem(url: missing)
        let queue = AVQueuePlayer(items: [item])
        player.services.queue.mount(queue)
        for _ in 0..<100 where item.status != .failed {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(item.status, .failed, "a missing segment file must fail to load")

        player.resume()

        XCTAssertEqual(player.lastError, .itemFailed, "the user must see why the audio does not play")
        XCTAssertFalse(player.isPlaying, "a failed item must not leave the player claiming playback")
    }
}
#endif
