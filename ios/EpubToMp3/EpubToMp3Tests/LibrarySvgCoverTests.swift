import XCTest
@testable import EpubToMp3

/// APPLE-PARITY-OF-FLUTTER-FIXES: an SVG cover must leave the book without a stored cover, so the drawn one is shown.
final class LibrarySvgCoverTests: XCTestCase {
    private let svg = Data("""
    <?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" \
    viewBox="0 0 200 300"><image width="200" height="300" xlink:href="picture.jpg"/></svg>
    """.utf8)

    func testSvgIsNotStoredAsACover() {
        XCTAssertNil(LibraryCoverThumbnail.downsampleCover(svg))
    }

    func testAStoredSvgCoverIsDroppedOnLoad() throws {
        let book = BookEntity(id: "synthetic", title: "Synthetic", author: nil, bookmark: Data([1]),
                              displayFilename: "synthetic.epub", addedAt: Date(), coverPNG: svg, fileType: .epub)
        guard case let .success((books, migrated)) = LibraryIndexCodec.decode(data: try JSONEncoder().encode([book])) else {
            return XCTFail("index must decode")
        }
        XCTAssertNil(books.first?.coverPNG)
        XCTAssertTrue(migrated)
    }
}
