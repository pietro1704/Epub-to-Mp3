import CryptoKit
import Foundation

/// Large EPUB resources (pictures) live in content-addressed files next to a book's payload
/// instead of inside it, so a cold read decodes text only and images load when a chapter renders.
extension LocalFulltextCache {
    /// Resources up to this many decoded bytes stay inline in the payload.
    static let inlineResourceLimitBytes = 32 * 1_024
    /// Upper bound of decoded payload text the process-warm cache may retain.
    static let memoryCostLimitBytes = 64 * 1_024 * 1_024
    static let resourceDirectoryExtension = "resources"

    /// `<book>.resources`, beside the book's `plist`.
    static func resourceDirectory(bookId: String) -> URL? {
        guard let safe = sanitizedBookID(bookId), let directory else { return nil }
        return directory.appendingPathComponent("\(safe).\(resourceDirectoryExtension)", isDirectory: true)
    }

    /// Bytes of a resource file named by `Resource.file` (`<book>.resources/<sha256>`).
    static func resourceData(relativePath: String) -> Data? {
        guard let url = resourceURL(relativePath: relativePath) else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func resourceURL(relativePath: String) -> URL? {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let directory,
              parts[0].hasSuffix(".\(resourceDirectoryExtension)"),
              parts[0].dropLast(resourceDirectoryExtension.count + 1).allSatisfy({ $0.isLetter || $0.isNumber }),
              parts[1].count == 64, parts[1].allSatisfy({ $0.isHexDigit }) else { return nil }
        return directory.appendingPathComponent(String(parts[0]), isDirectory: true)
            .appendingPathComponent(String(parts[1]))
    }

    static func hasInlineLargeResources(_ payload: EbookFulltext) -> Bool {
        payload.chapters.contains { chapter in
            chapter.resources?.contains { isLargeInline($0) } == true
        }
    }

    private static func isLargeInline(_ resource: EbookFulltext.Chapter.Resource) -> Bool {
        guard let encoded = resource.dataBase64 else { return false }
        return encoded.utf8.count / 4 * 3 > inlineResourceLimitBytes
    }

    /// True when every file a resource names is still on disk.
    static func resourceFilesExist(for payload: EbookFulltext) -> Bool {
        payload.chapters.allSatisfy { chapter in
            chapter.resources?.allSatisfy { resource in
                guard let file = resource.file else { return true }
                return resourceURL(relativePath: file)
                    .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            } ?? true
        }
    }

    /// Moves large inline resources into files. A resource that cannot be written stays inline.
    static func externalizingResources(_ payload: EbookFulltext, bookId: String) -> EbookFulltext {
        guard hasInlineLargeResources(payload), let directory = resourceDirectory(bookId: bookId) else {
            return payload
        }
        let name = directory.lastPathComponent
        let fileManager = FileManager.default
        return payload.mappingResources { resources in
            resources.map { resource in
                guard isLargeInline(resource), let encoded = resource.dataBase64,
                      let data = Data(base64Encoded: encoded), !data.isEmpty else { return resource }
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                let url = directory.appendingPathComponent(digest)
                do {
                    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                    if !fileManager.fileExists(atPath: url.path) {
                        try data.write(to: url, options: [.atomic])
                    }
                } catch {
                    return resource
                }
                return .init(href: resource.href, mediaType: resource.mediaType,
                             dataBase64: nil, file: "\(name)/\(digest)")
            }
        }
    }

    /// Removes files of this book that the committed payload no longer names.
    static func pruneUnreferencedResources(bookId: String, keeping payload: EbookFulltext) {
        guard let directory = resourceDirectory(bookId: bookId),
              let entries = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let kept = Set(payload.chapters.flatMap { $0.resources ?? [] }
            .compactMap { $0.file?.split(separator: "/").last.map(String.init) })
        for entry in entries where !kept.contains(entry) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry))
        }
        if kept.isEmpty { try? FileManager.default.removeItem(at: directory) }
    }

    static func resourceBytes(in directory: URL) -> Int64 {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return entries.reduce(Int64(0)) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Approximate decoded size of a payload: the cost the warm cache charges for it.
    static func memoryCost(of payload: EbookFulltext) -> Int {
        var total = 0
        for chapter in payload.chapters {
            total += chapter.text.utf8.count
            total += chapter.speechText?.utf8.count ?? 0
            total += chapter.html?.utf8.count ?? 0
            total += chapter.css?.utf8.count ?? 0
            for resource in chapter.resources ?? [] {
                total += resource.dataBase64?.utf8.count ?? 0
            }
        }
        return total
    }
}

extension EbookFulltext.Chapter.Resource {
    /// The resource bytes, from the payload or from the file next to it.
    func imageData() -> Data? {
        if let dataBase64, let data = Data(base64Encoded: dataBase64) { return data }
        return file.flatMap { LocalFulltextCache.resourceData(relativePath: $0) }
    }
}
