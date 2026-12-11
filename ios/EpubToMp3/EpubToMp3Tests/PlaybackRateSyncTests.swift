import XCTest
import Combine
@testable import EpubToMp3

/// The Settings speed and the player's speed are one preference: the saved speed
/// must reach the player on launch, and a speed chosen in the player must be saved.
@MainActor
final class PlaybackRateSyncTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: UUID().uuidString)!
    }

    func testSavedSpeedIsAppliedToTheNewPlayer() {
        let defaults = makeDefaults()
        AppSettings(defaults: defaults).playbackRate = .x150
        let settings = AppSettings(defaults: defaults)
        let player = AudioPlayer(location: ReaderLocation(defaults: makeDefaults()))
        XCTAssertEqual(player.rate, .x100)

        let sync = PlaybackRateSync(settings: settings, player: player)
        withExtendedLifetime(sync) { XCTAssertEqual(player.rate, .x150) }
    }

    func testSpeedChosenInThePlayerIsSaved() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        let player = AudioPlayer(location: ReaderLocation(defaults: makeDefaults()))
        let sync = PlaybackRateSync(settings: settings, player: player)
        withExtendedLifetime(sync) {
            player.setRate(.x200)
            XCTAssertEqual(settings.playbackRate, .x200)
            XCTAssertEqual(AppSettings(defaults: defaults).playbackRate, .x200)
        }
    }
}
