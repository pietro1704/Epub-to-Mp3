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

    private func makeLibrary(speeds: [String: Float?]) -> LibraryStore {
        let defaults = makeDefaults()
        let books = speeds.map { id, speed -> BookEntity in
            var book = BookEntity(id: id, title: id, bookmark: Data([1]), displayFilename: "\(id).epub", addedAt: Date())
            book.playbackSpeed = speed
            return book
        }
        defaults.set(try? JSONEncoder().encode(books), forKey: "library.books.v1")
        return LibraryStore(defaults: defaults)
    }

    func testOpeningABookAppliesItsOwnSpeedElseTheGeneralOne() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.playbackRate = .x100
        let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
        let library = makeLibrary(speeds: ["fast": PlaybackRate.x150.rawValue, "plain": nil])
        let sync = PlaybackRateSync(settings: settings, player: player, library: library)
        withExtendedLifetime(sync) {
            player.location.bindPlayingBook("fast", chapter: 0)
            XCTAssertEqual(player.rate, .x150)
            player.location.bindPlayingBook("plain", chapter: 0)
            XCTAssertEqual(player.rate, .x100, "A book without its own speed plays at the general speed.")
        }
    }

    func testSpeedChosenWhileABookPlaysIsKeptOnThatBookOnly() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.playbackRate = .x100
        let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
        let library = makeLibrary(speeds: ["a": nil, "b": nil])
        let sync = PlaybackRateSync(settings: settings, player: player, library: library)
        withExtendedLifetime(sync) {
            player.location.bindPlayingBook("a", chapter: 0)
            player.setRate(.x200)
            XCTAssertEqual(library.playbackSpeed(of: "a"), PlaybackRate.x200.rawValue)
            XCTAssertNil(library.playbackSpeed(of: "b"))
            XCTAssertEqual(settings.playbackRate, .x100, "The general speed is not changed by a book's speed.")
            player.location.bindPlayingBook("b", chapter: 0)
            XCTAssertEqual(player.rate, .x100)
            player.location.bindPlayingBook("a", chapter: 0)
            XCTAssertEqual(player.rate, .x200)
        }
    }

    func testChangingTheGeneralSpeedInSettingsReachesThePlayer() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        let player = AudioPlayer(location: ReaderLocation(defaults: makeDefaults()))
        let sync = PlaybackRateSync(settings: settings, player: player)
        withExtendedLifetime(sync) {
            settings.playbackRate = .x150
            XCTAssertEqual(player.rate, .x150)
            settings.playbackRate = .x200
            XCTAssertEqual(player.rate, .x200)
        }
    }
}
