import Foundation

/// Reader text that older builds cached at
/// `<documents>/Audiobooks/<jobId>/fulltext.json`. Kept so existing libraries
/// can still be read, migrated and removed.
enum FulltextStore {

    private final class EvictionState: @unchecked Sendable {
        let lock = NSLock()
        var jobIds: Set<String> = []
    }

    private static let evictionState = EvictionState()
    /// Storage layout shared with `AudiobookDownloads` so a single
    /// audiobook folder owns both audio and reader text.
    /// Nil when `jobId` is not a safe single path component (see `LegacyJobDirectory`).
    static func fulltextURL(for jobId: String, root: URL? = nil, operation: String = #function) -> URL? {
        guard let base = LegacyJobDirectory.directory(for: jobId,
            under: root ?? AudiobookDownloadStorage.audiobooksRoot(), operation: operation) else { return nil }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("fulltext.json")
    }

    static func loadFromDisk(jobId: String, root: URL? = nil) -> EbookFulltext? {
        guard !isEvicted(jobId: jobId) else { return nil }
        guard let url = fulltextURL(for: jobId, root: root),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(EbookFulltext.self, from: data)
    }

    static func saveToDisk(_ payload: EbookFulltext, root: URL? = nil) throws {
        guard let url = fulltextURL(for: payload.jobId, root: root) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        // Only a save that can land clears the eviction tombstone.
        clearEvicted(jobId: payload.jobId)
        let data = try JSONEncoder().encode(payload)
        try data.write(to: url, options: .atomic)
    }

    /// Mark ``jobId`` as evicted so its cached text is no longer served
    /// after the book leaves the library. A later successful save for the same job clears the
    /// tombstone.
    private static func markEvicted(jobId: String) {
        evictionState.lock.lock()
        evictionState.jobIds.insert(jobId)
        evictionState.lock.unlock()
    }

    private static func clearEvicted(jobId: String) {
        evictionState.lock.lock()
        evictionState.jobIds.remove(jobId)
        evictionState.lock.unlock()
    }

    private static func isEvicted(jobId: String) -> Bool {
        evictionState.lock.lock()
        let result = evictionState.jobIds.contains(jobId)
        evictionState.lock.unlock()
        return result
    }

    /// Remove the on-disk fulltext cache for ``jobId``.
    /// Used by the library delete cascade (slice 48) so a removed book
    /// does not leave its parsed reader text behind on disk.
    /// Missing files are treated as success. An unsafe job id removes
    /// nothing and returns false without interrupting the caller's cascade.
    @discardableResult
    static func evict(jobId: String) -> Bool {
        markEvicted(jobId: jobId)
        guard let url = fulltextURL(for: jobId) else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch CocoaError.fileNoSuchFile {
            return true
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileNoSuchFileError {
            return true
        } catch {
            return false
        }
    }
}
