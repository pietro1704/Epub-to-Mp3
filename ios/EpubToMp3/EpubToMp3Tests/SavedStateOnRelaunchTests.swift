import XCTest
@testable import EpubToMp3

/// Saved preferences must be what the app shows right after a relaunch, without touching the control again:
/// the playback speed (general and per book) and the reader font size.
@MainActor
final class SavedStateOnRelaunchTests: XCTestCase {
    private func makeDefaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }

    private func book(_ id: String) -> BookEntity {
        BookEntity(id: id, title: id, bookmark: Data([1]), displayFilename: "\(id).epub", addedAt: Date())
    }

    func testGeneralSpeedSurvivesARelaunch() {
        let defaults = makeDefaults()
        do {
            let settings = AppSettings(defaults: defaults)
            let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
            let sync = PlaybackRateSync(settings: settings, player: player, library: LibraryStore(defaults: defaults))
            withExtendedLifetime(sync) { player.setRate(.x175) }
        }
        let settings = AppSettings(defaults: defaults)
        let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
        let sync = PlaybackRateSync(settings: settings, player: player, library: LibraryStore(defaults: defaults))
        withExtendedLifetime(sync) { XCTAssertEqual(player.rate, .x175) }
    }

    func testBookSpeedSurvivesARelaunchWithTheBookStillBound() throws {
        let defaults = makeDefaults()
        defaults.set(try JSONEncoder().encode([book("a"), book("b")]), forKey: "library.books.v1")
        do {
            let settings = AppSettings(defaults: defaults)
            let location = ReaderLocation(defaults: defaults)
            let player = AudioPlayer(location: location)
            let library = LibraryStore(defaults: defaults)
            let sync = PlaybackRateSync(settings: settings, player: player, library: library)
            withExtendedLifetime(sync) {
                location.bindPlayingBook("a", chapter: 0)
                player.setRate(.x200)
                location.bindPlayingBook("b", chapter: 0)
                player.setRate(.x075)
                location.bindPlayingBook("a", chapter: 0)
            }
            try library.flushPersistenceSync()
        }
        let settings = AppSettings(defaults: defaults)
        let player = AudioPlayer(location: ReaderLocation(defaults: defaults))
        let library = LibraryStore(defaults: defaults)
        let sync = PlaybackRateSync(settings: settings, player: player, library: library)
        withExtendedLifetime(sync) {
            XCTAssertEqual(player.location.playingBookID, "a")
            XCTAssertEqual(player.rate, .x200, "The book playing at quit keeps its own speed.")
            player.location.bindPlayingBook("b", chapter: 0)
            XCTAssertEqual(player.rate, .x075)
            XCTAssertEqual(settings.playbackRate, .x100, "A book's speed is not the general speed.")
        }
    }

    func testReaderFontSizeSurvivesARelaunch() {
        let defaults = makeDefaults()
        AppSettings(defaults: defaults).readerFontSize = 4
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.readerFontSize, 4)
        XCTAssertEqual(ReaderTextSettings(settings: settings).fontSize, 4)
    }
}
