import Foundation

/// Which prepared data a reader may show without reading the book again, shared by the Mac and iOS readers.
enum ReaderPreparedCache {
    private static func titleRepairKey(_ bookID: String) -> String { "reader.titleRepairAttempted.\(bookID)" }

    /// The cached fulltext, unless it has nothing readable or only generated titles that one new read may repair.
    static func usable(_ cached: EbookFulltext?, bookID: String,
                       defaults: UserDefaults = .standard) -> (payload: EbookFulltext?, repairsTitles: Bool) {
        let repairsTitles = cached?.chapters.contains(where: { $0.hasGeneratedName }) == true
        let readable = cached?.chapters.contains(where: { $0.hasReadableContent }) == true
        let rejected = !readable || (repairsTitles && !defaults.bool(forKey: titleRepairKey(bookID)))
        return (rejected ? nil : cached, repairsTitles)
    }

    /// The book was read again: its titles are as good as the source has them.
    static func markTitlesRepaired(bookID: String, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: titleRepairKey(bookID))
    }

    /// Whether a prepared chapter still matches its source file and the catalog it was taken from.
    static func isCurrent(_ snapshot: PreparedReaderChapterStore.Snapshot, bookID: String) -> Bool {
        guard let url = LocalFulltextCache.storageURL(bookId: bookID),
              let catalog = snapshot.catalogChapters, catalog.count == snapshot.chapterCount,
              catalog.indices.contains(snapshot.chapterOrdinal),
              catalog[snapshot.chapterOrdinal].index > 0,
              catalog[snapshot.chapterOrdinal].index - 1 == snapshot.chapter.zeroBasedEpubIndex else { return false }
        return PreparedReaderChapterStore.sourceMatches(snapshot, fulltextURL: url)
    }
}
