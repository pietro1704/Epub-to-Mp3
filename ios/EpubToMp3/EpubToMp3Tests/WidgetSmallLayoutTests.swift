import ImageIO
import SwiftUI
import XCTest
@testable import EpubToMp3

/// The "Now Playing" widgets must keep its cover and texts inside the tile.
final class WidgetSmallLayoutTests: XCTestCase {
    @MainActor
    func testCoverAndTextsStayInsideTheSmallTile() throws {
        try skipWhereImageRendererAborts()
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("ImageRenderer needs iOS 16") }
        for side in [CGFloat(141), 155, 170] {
            let view = NowPlayingSmallView(entry: try sampleEntry())
            let pixels = try render(view, width: side, height: side)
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

    @MainActor
    func testCoverStaysInsideTheMediumTile() throws {
        try skipWhereImageRendererAborts()
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("ImageRenderer needs iOS 16") }
        for (width, height) in [(CGFloat(292), CGFloat(141)), (329, 155), (364, 170)] {
            let view = NowPlayingMediumView(entry: try sampleEntry()) { EmptyView() }
            let pixels = try render(view, width: width, height: height)
            let cover = pixels.bounds { r, g, b in r > 200 && g < 60 && b < 60 }
            XCTAssertGreaterThanOrEqual(cover.minX, 7, "cover left at \(width)")
            XCTAssertLessThanOrEqual(cover.maxX, Int(width) / 2, "cover right at \(width)")
            XCTAssertGreaterThanOrEqual(cover.minY, 7, "cover top at \(width)")
            XCTAssertLessThanOrEqual(cover.maxY, Int(height) - 7, "cover bottom at \(width)")
        }
    }

    /// On a virtualized Intel Mac (the hosted CI runner) `ImageRenderer` aborts the whole test
    /// process in Metal ("Target device architecture is nil"). Real Intel Macs and arm64 render.
    private func skipWhereImageRendererAborts() throws {
        #if os(macOS) && arch(x86_64)
        var virtualized: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.hv_vmm_present", &virtualized, &size, nil, 0) == 0, virtualized == 1 {
            throw XCTSkip("ImageRenderer aborts in Metal on a virtualized Intel Mac")
        }
        #endif
    }

    private func sampleEntry() throws -> NowPlayingEntry {
        NowPlayingEntry(
            date: Date(timeIntervalSince1970: 0),
            title: "Marinheiro Azul do Farol (Contos do Farol)", author: "Autora Sintética",
            chapterName: "Capítulo sintético com um nome longo", chapterIndex: 11, progress: 0.4,
            isPlaying: true, coverData: try redPortraitCover(), bookId: "synthetic",
            chapterRemainingSeconds: 3_540, bookRemainingSeconds: 45_240, totalChapters: 48
        )
    }

    @available(iOS 16.0, macOS 13.0, *)
    @MainActor
    private func render(_ view: some View, width: CGFloat, height: CGFloat) throws -> Pixels {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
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
