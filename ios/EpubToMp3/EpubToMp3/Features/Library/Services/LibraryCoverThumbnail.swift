import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LibraryCoverThumbnail {
    // MARK: - Cover downsampling

    /// Maximum pixel dimensions for stored cover art. Widget surfaces
    /// render at ~200x300pt max, so anything larger wastes UserDefaults
    /// space. Downsampled covers use JPEG compression (0.7 quality) to
    /// stay under ~30-50 KB per book.
    private static let coverMaxWidth = 200.0
    private static let coverMaxHeight = 300.0
    /// JPEG quality factor. 0.7 gives a good balance between size and
    /// visual fidelity at thumbnail resolution.
    private static let coverJPEGQuality = 0.7
    /// Any cover blob larger than this threshold is considered oversized
    /// and will be downsampled. Prevents large PNG/JPEG data from
    /// bloating the shared UserDefaults (which has a ~4 MB practical
    /// limit across the App Group suite).
    static let coverMaxBytes = 80_000

    static func isSVG(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4_096), as: UTF8.self)
        return head.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" }).hasPrefix("<")
            && head.range(of: "<svg", options: .caseInsensitive) != nil
    }

    /// Re-encode oversized raster covers as bounded JPEG thumbnails.
    static func downsampleCover(_ data: Data?) -> Data? {
        // Without a stored SVG cover the library draws its own.
        guard let data, !data.isEmpty, !isSVG(data) else { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width.isFinite, height.isFinite, width > 0, height > 0 else { return data }

        // EXIF orientations 5–8 swap the displayed axes.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let (displayWidth, displayHeight) = (5...8).contains(orientation) ? (height, width) : (width, height)
        let scale = min(coverMaxWidth / displayWidth, coverMaxHeight / displayHeight, 1)
        guard scale < 1 || data.count > coverMaxBytes else { return data }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int((max(width, height) * scale).rounded(.down))),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let encoded = NSMutableData()
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil)
        else { return data }
        let jpegOptions = [kCGImageDestinationLossyCompressionQuality: coverJPEGQuality] as CFDictionary
        CGImageDestinationAddImage(destination, thumbnail, jpegOptions)
        return CGImageDestinationFinalize(destination) ? encoded as Data : data
    }
}
