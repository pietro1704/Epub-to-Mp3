import MediaPlayer
import XCTest
@testable import EpubToMp3

/// A speed change must reach the system Now Playing bar at once, from every
/// entry point, with a timeline the lock screen can extrapolate at wall pace.
@MainActor
final class NowPlayingSpeedChangeTests: XCTestCase {
    private func makePlayer() throws -> (AudioPlayer, () -> [[String: Any]]) {
        let suite = "now-playing-speed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        var published: [[String: Any]] = []
        player.services.publication.write = { if let info = $0 { published.append(info) } }
        player.playbackPlayingChanged(true)
        player.playbackClock.update(positionSeconds: 30, durationSeconds: 120)
        return (player, { published })
    }

    private func number(_ info: [String: Any], _ key: String) -> Double? {
        (info[key] as? NSNumber)?.doubleValue
    }

    func testSpeedChangeRepublishesElapsedDurationAndRateAtTheChosenSpeed() throws {
        let (player, published) = try makePlayer()
        player.setRate(.x200)
        let info = try XCTUnwrap(published().last)
        XCTAssertEqual(try XCTUnwrap(number(info, MPNowPlayingInfoPropertyElapsedPlaybackTime)), 15, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(number(info, MPMediaItemPropertyPlaybackDuration)), 60, accuracy: 0.01)
        XCTAssertEqual(number(info, MPNowPlayingInfoPropertyPlaybackRate), 1,
                       "The timeline is already in speed-adjusted seconds, so the system advances it at wall pace")
        XCTAssertEqual(number(info, MPNowPlayingInfoPropertyDefaultPlaybackRate), 1)
    }

    func testReturningToNormalSpeedRestoresTheAudioDuration() throws {
        let (player, published) = try makePlayer()
        player.setRate(.x200)
        player.setRate(.x100)
        let info = try XCTUnwrap(published().last)
        XCTAssertEqual(try XCTUnwrap(number(info, MPMediaItemPropertyPlaybackDuration)), 120, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(number(info, MPNowPlayingInfoPropertyElapsedPlaybackTime)), 30, accuracy: 0.01)
    }

    func testPausedSpeedChangeKeepsTheTimelineStopped() throws {
        let (player, published) = try makePlayer()
        player.playbackPlayingChanged(false)
        player.setRate(.x200)
        let info = try XCTUnwrap(published().last)
        XCTAssertEqual(number(info, MPNowPlayingInfoPropertyPlaybackRate), 0)
        XCTAssertEqual(try XCTUnwrap(number(info, MPMediaItemPropertyPlaybackDuration)), 60, accuracy: 0.01)
    }
}
