import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
#if SWIFT_PACKAGE
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

final class LibraryCoverStorageTests: XCTestCase {
    func testCompressedCoverStillFitsStoredPixelBounds() throws {
        let original = try makeJPEG(width: 1_200, height: 1_800)
        XCTAssertLessThan(original.count, LibraryCoverThumbnail.coverMaxBytes)
        let cover = try XCTUnwrap(LibraryCoverThumbnail.downsampleCover(original))
        let size = try pixelSize(of: cover)
        XCTAssertEqual(size.width, 200)
        XCTAssertEqual(size.height, 300)
    }

    func testRotatedCoverFitsItsDisplayedBounds() throws {
        let original = try makeJPEG(width: 1_800, height: 1_200, orientation: 6)
        let cover = try XCTUnwrap(LibraryCoverThumbnail.downsampleCover(original))
        let size = try pixelSize(of: cover)
        XCTAssertEqual(size.width, 200)
        XCTAssertEqual(size.height, 300)
    }

    func testAlreadyBoundedCoverKeepsItsOriginalBytes() throws {
        let original = try makeJPEG(width: 200, height: 300)
        XCTAssertEqual(LibraryCoverThumbnail.downsampleCover(original), original)
    }

    private func makeJPEG(width: Int, height: Int, orientation: Int = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixelSize(of data: Data) throws -> (width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int)
        return (width, height)
    }
}
