import ImageIO
import SwiftUI
import XCTest
@testable import EpubToMp3

/// The small "Now Playing" widget must keep its cover and texts inside the tile.
final class WidgetSmallLayoutTests: XCTestCase {
    @MainActor
    func testCoverAndTextsStayInsideTheSmallTile() throws {
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("ImageRenderer needs iOS 16") }
        for side in [CGFloat(141), 155, 170] {
            let pixels = try render(side: side)
            let cover = pixels.bounds { r, g, b in r > 30 && g < r / 3 && b < r / 3 }
            XCTAssertGreaterThanOrEqual(cover.minY, 7, "cover top at \(side)")
            XCTAssertLessThanOrEqual(cover.maxY, Int(side) - 7, "cover bottom at \(side)")
            // White and grey text pixels, which a red cover cannot produce.
            let text = pixels.bounds { _, g, b in g > 90 && b > 90 }
            XCTAssertGreaterThanOrEqual(text.minX, 8, "text left at \(side)")
            XCTAssertLessThanOrEqual(text.maxX, Int(side) - 8, "text right at \(side)")
            XCTAssertLessThanOrEqual(text.maxY, Int(side) - 8, "text bottom at \(side)")
        }
    }

    @available(iOS 16.0, macOS 13.0, *)
    @MainActor
    private func render(side: CGFloat) throws -> Pixels {
        let entry = NowPlayingEntry(
            date: Date(timeIntervalSince1970: 0),
            title: "Marinheiro Azul do Farol (Contos do Farol)", author: "Autora Sintética",
            chapterName: "Capítulo sintético com um nome longo", chapterIndex: 11, progress: 0.4,
            isPlaying: true, coverData: try redPortraitCover(), bookId: "synthetic",
            chapterRemainingSeconds: 3_540, bookRemainingSeconds: 45_240, totalChapters: 48
        )
        let renderer = ImageRenderer(content: NowPlayingSmallView(entry: entry)
            .frame(width: side, height: side))
        renderer.scale = 1
        return try Pixels(XCTUnwrap(renderer.cgImage))
    }

    private func redPortraitCover() throws -> Data {
        let context = try XCTUnwrap(Pixels.context(width: 200, height: 300))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

private struct Pixels {
    let width: Int, height: Int
    let bytes: [UInt8]

    static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        let context = try XCTUnwrap(Self.context(width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try XCTUnwrap(context.data)
        bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                          count: width * height * 4))
    }

    /// Bounds of the matching pixels, top row first; `max` values are exclusive.
    func bounds(_ matches: (Int, Int, Int) -> Bool) -> (minX: Int, minY: Int, maxX: Int, maxY: Int) {
        var result = (minX: width, minY: height, maxX: 0, maxY: 0)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                guard matches(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])) else { continue }
                result = (min(result.minX, x), min(result.minY, y), max(result.maxX, x + 1), max(result.maxY, y + 1))
            }
        }
        return result
    }
}
