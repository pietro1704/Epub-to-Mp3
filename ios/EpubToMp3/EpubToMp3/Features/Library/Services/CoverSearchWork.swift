import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Searches report as they arrive; thumbnails are limited so they never delay them.
enum CoverLane { case search, thumbnail }

/// Sends one `converter_cover_search_json_v1` request and answers on the main actor.
typealias CoverWork = (CoverLane, Data, @escaping @MainActor (Data?) -> Void) -> Void

enum CoverSearchWork {
    private static let thumbnails: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// The requests block on the network, so they stay off the cooperative thread pool.
    static let live: CoverWork = { lane, request, completion in
        let run = {
            let reply = try? ConverterFFIAdapter.shared.coverSearchJSON(request: request)
            Task { @MainActor in completion(reply) }
        }
        switch lane {
        case .search: DispatchQueue.global(qos: .userInitiated).async { run() }
        case .thumbnail: thumbnails.addOperation { run() }
        }
    }

    /// Photos from Apple devices are often HEIC, which Rust does not decode.
    static func jpegFromHEIC(at url: URL, maxEdge: Int = 1_000, maxBytes: Int = 15 * 1_024 * 1_024) -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              type.conforms(to: .heic) || type.conforms(to: .heif) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        let encoded = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? encoded as Data : nil
    }
}

extension ConverterFFIAdapter {
    /// Cover search plan, source search, ranking and image loading; blocks on the network.
    func coverSearchJSON(request: Data) throws -> Data {
        let symbol = handle.flatMap { dlsym($0, "converter_cover_search_json_v1") }.map {
            unsafeBitCast($0, to: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        }
        return try callJSON(symbol, request: request)
    }
}

extension LibraryStore {
    /// Sets the cover the user picked, or restores the book's own with nil.
    func setChosenCover(_ cover: Data?, of bookID: String) {
        guard var book = books.first(where: { $0.id == bookID }) else { return }
        book.chosenCover = LibraryCoverThumbnail.downsampleCover(cover)
        update(book)
    }
}
