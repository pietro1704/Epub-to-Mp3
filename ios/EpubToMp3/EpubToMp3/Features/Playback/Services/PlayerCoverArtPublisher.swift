import Foundation

/// Picks the cover the system shows for playback and hands it to the player, for iOS and macOS alike.
/// The playing book wins over the open one; callers decide when the player is ready to publish.
@MainActor
enum PlayerCoverArtPublisher {
    static func cover(playingBookID: String?, readingBookID: String?, books: [BookEntity]) -> Data? {
        guard let id = playingBookID ?? readingBookID else { return nil }
        return books.first { $0.id == id }?.displayCoverPNG
    }

    static func publish(player: AudioPlayer, library: LibraryStore) {
        player.updateCoverArtData(cover(playingBookID: player.location.playingBookID,
                                        readingBookID: player.location.readingBookID, books: library.books))
    }
}
