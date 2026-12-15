#if os(iOS)
import Foundation

extension ReaderOpenJourney {
    /// Records usable controls only when the prepared snapshot on screen still
    /// matches its source and catalog.
    func recordControlsUsable(preparedSnapshot snapshot: PreparedReaderChapterStore.Snapshot?, bookID: String) {
        guard activeBookOpenJourneyID != nil else { return }
        if let snapshot, !ReaderPreparedCache.isCurrent(snapshot, bookID: bookID) { return }
        recordControlsUsable()
    }
}
#endif
