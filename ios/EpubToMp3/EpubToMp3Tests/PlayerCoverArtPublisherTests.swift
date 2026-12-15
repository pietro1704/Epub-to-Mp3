import XCTest
@testable import EpubToMp3

@MainActor
final class PlayerCoverArtPublisherTests: XCTestCase {
    private func book(_ id: String, cover: UInt8) -> BookEntity {
        var book = BookEntity(id: id, title: id, bookmark: Data([1]), displayFilename: "\(id).epub",
                              addedAt: Date(), fileType: .epub)
        book.coverPNG = Data([cover])
        return book
    }

    func testThePlayingBookWinsOverTheOpenOneAndAMissingBookHasNoCover() {
        let books = [book("open", cover: 1), book("playing", cover: 2)]
        XCTAssertEqual(PlayerCoverArtPublisher.cover(playingBookID: "playing", readingBookID: "open", books: books), books[1].displayCoverPNG)
        XCTAssertEqual(PlayerCoverArtPublisher.cover(playingBookID: nil, readingBookID: "open", books: books), books[0].displayCoverPNG)
        XCTAssertNil(PlayerCoverArtPublisher.cover(playingBookID: "gone", readingBookID: "open", books: books))
        XCTAssertNil(PlayerCoverArtPublisher.cover(playingBookID: nil, readingBookID: nil, books: books))
    }
}
