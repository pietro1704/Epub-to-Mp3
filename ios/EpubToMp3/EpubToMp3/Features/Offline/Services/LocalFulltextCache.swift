import Foundation

/// Durable prepared-reader content keyed by the imported book identifier.
///
/// The on-disk payload belongs in Application Support, not Caches: a cache
/// purge must never turn a warm book open back into a cold parse. The two
/// most recently opened payloads also stay in an automatically evictable
/// in-memory cache so returning to a book does not decode disk content again.
enum LocalFulltextCache {
    private final class PayloadBox: NSObject {
        let payload: EbookFulltext

        init(_ payload: EbookFulltext) {
            self.payload = payload
        }
    }

    private static let memoryCache: NSCache<NSString, PayloadBox> = {
        let cache = NSCache<NSString, PayloadBox>()
        cache.countLimit = 2
        cache.totalCostLimit = memoryCostLimitBytes
        cache.name = "com.pietrocode.epubtomp3.warm-reader-content"
        return cache
    }()
    private static let recentBookIDsKey = "readerWarmBookIDs.v1"
    @MainActor private static var backgroundPrewarm: Task<Void, Never>?
    private static let rebuildableCacheBudgetBytes: Int64 = 256 * 1_024 * 1_024

    static var directory: URL? {
        let dir = ApplicationSupportRoot.url()
            .appendingPathComponent("EpubToMp3", isDirectory: true)
            .appendingPathComponent("ReaderFulltext-v2", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true
        )
        return dir
    }

    /// Older parser payloads omitted declared EPUB navigation. Keep their location
    /// for explicit eviction only; importing them would restore the incorrect TOC.
    private static var legacyDirectory: URL? {
        guard let base = try? FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) else { return nil }
        return base.appendingPathComponent("fulltext-v5", isDirectory: true)
    }

    static func sanitizedBookID(_ bookId: String) -> String? {
        let safe = bookId.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
        return safe.isEmpty ? nil : safe
    }

    private static func fileURL(bookId: String, in directory: URL?, fileExtension: String = "json") -> URL? {
        guard let safe = sanitizedBookID(bookId), let directory else { return nil }
        return directory.appendingPathComponent("\(safe).\(fileExtension)")
    }

    /// The durable location of one prepared reader payload. Exposed for the
    /// cache contract and diagnostics; callers still use `read` and `save`.
    static func storageURL(bookId: String) -> URL? {
        fileURL(bookId: bookId, in: directory, fileExtension: "plist")
    }

    /// Returns a process-warm payload without touching disk. This is the
    /// reader's fast path: it can paint the saved chapter before any security
    /// bookmark or source document is opened.
    static func inMemoryPayload(bookId: String) -> EbookFulltext? {
        guard let safe = sanitizedBookID(bookId) else { return nil }
        return memoryCache.object(forKey: safe as NSString)?.payload
    }

    /// Drop only the process-warm copy. Durable reader content and recency stay untouched.
    static func evictInMemoryPayload(bookId: String) {
        guard let safe = sanitizedBookID(bookId) else { return }
        memoryCache.removeObject(forKey: safe as NSString)
    }

    /// Chapter count of already prepared content. It never parses the book and
    /// never takes a warm-reader slot from the books the reader keeps hot.
    static func storedChapterCount(bookId: String) -> Int? {
        let payload = inMemoryPayload(bookId: bookId)
            ?? readPayload(at: storageURL(bookId: bookId))
            ?? readPayload(at: fileURL(bookId: bookId, in: directory))
        return payload.flatMap { $0.chapters.isEmpty ? nil : $0.chapters.count }
    }

    /// Returns prepared fulltext when it is available locally. A corrupt
    /// payload falls through to the regular parser; it is never fatal.
    static func read(bookId: String) -> EbookFulltext? {
        readStored(bookId: bookId)?.applyingChapterNames(ChapterNameStore.shared.names(bookID: bookId))
    }

    private static func readStored(bookId: String) -> EbookFulltext? {
        guard !Task.isCancelled else { return nil }
        if let payload = inMemoryPayload(bookId: bookId) {
            return payload
        }

        let primary = readPayload(at: storageURL(bookId: bookId))
        guard !Task.isCancelled else { return nil }
        guard let payload = primary
                ?? readPayload(at: fileURL(bookId: bookId, in: directory)) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        // Text prepared before linked stylesheets were read lost the publisher's formatting.
        guard !payload.chapters.contains(where: { chapter in
            chapter.css == nil && chapter.html.map { !EpubFallbackResources.linkedStylesheetHrefs(in: $0).isEmpty } == true
        }) else { return nil }
        // So did pictures wrapped in SVG, which the HTML importer ignores.
        guard !payload.chapters.contains(where: { chapter in
            chapter.html.map { EpubFallbackResources.inliningSvgPictures($0) != $0 } == true
        }) else { return nil }
        // And the headings of a one-document book were not in its contents.
        guard !EpubHeadingContents.isStale(payload) else { return nil }
        // A payload whose image files were reclaimed or lost is stale: reparse the source.
        guard resourceFilesExist(for: payload) else { return nil }

        // Repair a missing/corrupt primary from a successfully decoded legacy payload, and move
        // the image bytes of a pre-M-02 payload into files once, on its first cold read.
        var result = payload
        if primary == nil || hasInlineLargeResources(payload), let durableURL = storageURL(bookId: bookId) {
            guard !Task.isCancelled else { return nil }
            result = write(payload, to: durableURL, bookId: bookId)
        }
        retainInMemory(result, bookId: bookId)
        return result
    }

    /// Saves durable prepared content and keeps it hot for the next open.
    static func save(_ payload: EbookFulltext, bookId: String) {
        guard let url = storageURL(bookId: bookId) else {
            retainInMemory(payload, bookId: bookId)
            return
        }
        retainInMemory(write(payload, to: url, bookId: bookId), bookId: bookId)
        _ = reclaimRebuildablePayloads(
            toMaximumBytes: rebuildableCacheBudgetBytes,
            preservingBookIDs: [bookId]
        )
    }

    /// Commits the fulltext source before creating a source-bound chapter
    /// projection. The projection must capture the identity of the final file,
    /// since `write` atomically replaces the previous cache file.
    static func saveAndPrepareReaderChapter(
        _ payload: EbookFulltext,
        bookId: String,
        chapterOrdinal: Int,
        store: PreparedReaderChapterStore
    ) async {
        save(payload, bookId: bookId)
        guard !Task.isCancelled,
              let fulltextURL = storageURL(bookId: bookId) else { return }
        try? await store.write(bookID: bookId, chapterOrdinal: chapterOrdinal, fulltextURL: fulltextURL)
    }

    /// Records a successful reader open. The retained payload count is capped
    /// by `memoryCache`; these identifiers let the next process prewarm the
    /// same two books from durable storage. Main-actor isolation serializes
    /// its read-modify-write of the recent list.
    @MainActor
    static func recordWarmOpen(bookId: String) {
        guard sanitizedBookID(bookId) != nil else { return }
        let existing = UserDefaults.standard.stringArray(forKey: recentBookIDsKey) ?? []
        let recents = ([bookId] + existing.filter { $0 != bookId }).prefix(2)
        UserDefaults.standard.set(Array(recents), forKey: recentBookIDsKey)
    }

    /// Start bounded utility work that foreground readers can revoke without waiting.
    @MainActor @discardableResult
    static func startPrewarmingRecentBooks(
        bookIDs: [String]? = nil,
        excludingBookIDs: Set<String> = [],
        readBook: @escaping @Sendable (String) -> Void = { _ = LocalFulltextCache.read(bookId: $0) }
    ) -> Task<Void, Never> {
        cancelPrewarming()
        let task = Task.detached(priority: .utility) {
            prewarmRecentBooks(bookIDs: bookIDs, excludingBookIDs: excludingBookIDs, readBook: readBook)
        }
        backgroundPrewarm = task
        return task
    }

    @MainActor static func cancelPrewarming() {
        backgroundPrewarm?.cancel()
        backgroundPrewarm = nil
    }

    static func prewarmRecentBooks(
        bookIDs: [String]? = nil,
        excludingBookIDs: Set<String> = [],
        readBook: @Sendable (String) -> Void = { _ = LocalFulltextCache.read(bookId: $0) }
    ) {
        let recents = bookIDs ?? UserDefaults.standard.stringArray(forKey: recentBookIDsKey) ?? []
        for bookID in recents.lazy.filter({ !excludingBookIDs.contains($0) }).prefix(2) {
            guard !Task.isCancelled else { return }
            readBook(bookID)
        }
    }

    /// Drop all prepared-reader state for a book when the listener removes it
    /// or explicitly clears its cache.
    static func evict(bookId: String) {
        guard let safe = sanitizedBookID(bookId) else { return }
        memoryCache.removeObject(forKey: safe as NSString)
        removePayload(at: storageURL(bookId: bookId))
        removePayload(at: fileURL(bookId: bookId, in: directory))
        removePayload(at: fileURL(bookId: bookId, in: legacyDirectory))
        removePayload(at: resourceDirectory(bookId: bookId))
        let existing = UserDefaults.standard.stringArray(forKey: recentBookIDsKey) ?? []
        UserDefaults.standard.set(existing.filter { sanitizedBookID($0) != safe }, forKey: recentBookIDsKey)
    }

    /// Drop any durable payload whose `bookId` is no longer in the library.
    @discardableResult
    static func pruneOrphans(
        validBookIds: Set<String>, directory overrideDirectory: URL? = nil,
        defaults: UserDefaults = .standard
    ) -> Int {
        guard let dir = overrideDirectory ?? directory else { return 0 }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let validIDs = Set(validBookIds.compactMap(sanitizedBookID))
        var removed = 0
        for url in entries where ["json", "plist", resourceDirectoryExtension].contains(url.pathExtension) {
            let bookId = url.deletingPathExtension().lastPathComponent
            guard !validIDs.contains(bookId) else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil {
                removed += 1
            }
            memoryCache.removeObject(forKey: bookId as NSString)
        }
        let existing = defaults.stringArray(forKey: recentBookIDsKey) ?? []
        defaults.set(existing.filter { sanitizedBookID($0).map(validIDs.contains) ?? false }, forKey: recentBookIDsKey)
        return removed
    }

    /// Bounds only parsed reader payloads, which can always be rebuilt from
    /// the source book. Locally generated audiobook audio lives elsewhere and
    /// is deliberately never considered by this reclamation policy.
    @discardableResult
    static func reclaimRebuildablePayloads(
        toMaximumBytes maximumBytes: Int64,
        preservingBookIDs: Set<String> = [],
        directory overrideDirectory: URL? = nil
    ) -> [String] {
        guard let directory = overrideDirectory ?? self.directory else { return [] }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let candidates = entries.compactMap { url -> (bookID: String, url: URL, bytes: Int64, modified: Date)? in
            guard ["json", "plist"].contains(url.pathExtension),
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            else { return nil }
            return (
                bookID: url.deletingPathExtension().lastPathComponent,
                url: url,
                bytes: Int64(values.fileSize ?? 0) + (url.pathExtension == "plist" ? resourceBytes(
                    in: url.deletingPathExtension().appendingPathExtension(resourceDirectoryExtension)) : 0),
                modified: values.contentModificationDate ?? .distantPast
            )
        }
        var totalBytes = candidates.reduce(Int64(0)) { $0 + $1.bytes }
        guard totalBytes > maximumBytes else { return [] }

        let preservedIDs = Set(preservingBookIDs.compactMap(sanitizedBookID))
        var removed: [String] = []
        for candidate in candidates.sorted(by: { $0.modified < $1.modified }) {
            guard totalBytes > maximumBytes,
                  !preservedIDs.contains(candidate.bookID),
                  (try? FileManager.default.removeItem(at: candidate.url)) != nil
            else { continue }
            if candidate.url.pathExtension == "plist" {
                try? FileManager.default.removeItem(
                    at: candidate.url.deletingPathExtension().appendingPathExtension(resourceDirectoryExtension))
            }
            totalBytes -= candidate.bytes
            memoryCache.removeObject(forKey: candidate.bookID as NSString)
            removed.append(candidate.bookID)
        }
        return removed
    }

    private static func retainInMemory(_ payload: EbookFulltext, bookId: String) {
        guard let safe = sanitizedBookID(bookId) else { return }
        memoryCache.setObject(PayloadBox(payload), forKey: safe as NSString, cost: memoryCost(of: payload))
    }

    private static func readPayload(at url: URL?) -> EbookFulltext? {
        guard !Task.isCancelled, let url,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        if let payload = try? PropertyListDecoder().decode(EbookFulltext.self, from: data) { return payload }
        guard !Task.isCancelled else { return nil }
        return try? JSONDecoder().decode(EbookFulltext.self, from: data)
    }

    /// Writes the payload with its large resources moved into content-addressed files first, so
    /// the plist never holds image bytes. Files land before the plist that names them. Returns the
    /// payload the plist describes; on any write failure the payload stays inline and unchanged.
    @discardableResult
    private static func write(_ payload: EbookFulltext, to url: URL, bookId: String) -> EbookFulltext {
        let stored = externalizingResources(payload, bookId: bookId)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(stored) else { return payload }
        guard (try? data.write(to: url, options: [.atomic])) != nil else { return payload }
        pruneUnreferencedResources(bookId: bookId, keeping: stored)
        return stored
    }

    private static func removePayload(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
