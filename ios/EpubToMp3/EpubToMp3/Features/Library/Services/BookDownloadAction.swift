import Foundation
#if os(macOS)
import AppKit
#endif

/// Library "Download" for one book on Mac, iPhone and iPad, acting directly without an
/// intermediate screen. Audio is resolved by book and job identity, never by title.
@MainActor
struct BookDownloadAction {
    typealias SnapshotLoader = @MainActor (String) async -> JobSnapshot?
    typealias Enqueuer = @MainActor (JobSnapshot) async -> Void

    let library: LibraryStore
    /// The snapshot currently loaded in the player, if any.
    var currentSnapshot: () -> JobSnapshot? = { nil }
    /// The book and job of a live local streaming session that has not been recorded yet.
    var streamingOwner: () -> (bookID: String, jobID: String)? = { nil }
    /// There is no audio to keep and no cancelled conversion to continue.
    let presentUnavailable: () async -> Void
    /// False once a newer request replaced this one.
    var isCurrent: @MainActor () -> Bool = { true }
    var loadSnapshot: SnapshotLoader = BookDownloadAction.persistedSnapshot
    /// Keeps these chapters offline, converting the ones without audio.
    var keep: @MainActor (BookEntity, JobSnapshot, [Int]) -> Void = { _, _, _ in }
    var enqueue: Enqueuer = { await AudiobookDownloads.shared.enqueueAll(snapshot: $0, baseURL: nil) }
    /// Continues the book's cancelled conversion and records it. False when there is none.
    var resume: @MainActor (String) async -> Bool = { _ in false }

    /// Returns whether a download of the book started.
    @discardableResult
    func download(bookID: String) async -> Bool {
        guard let book = library.books.first(where: { $0.id == bookID }) else { return false }
        if let live = ownedLiveSnapshot(for: book), !live.playableChapters.isEmpty {
            return await keepOffline(book, live)
        }
        if let jobID = book.lastJobId {
            let persisted = await loadSnapshot(jobID)
            // The book may have been removed or reconverted while the snapshot loaded.
            guard isCurrent(), library.books.first(where: { $0.id == bookID })?.lastJobId == jobID else { return false }
            if let persisted, persisted.jobId == jobID, !persisted.playableChapters.isEmpty {
                return await keepOffline(book, persisted)
            }
        }
        guard await resume(bookID) else {
            if isCurrent() { await presentUnavailable() }
            return false
        }
        // A run that was cancelled again records no job: nothing to keep, nothing to say.
        guard let updated = library.books.first(where: { $0.id == bookID })?.lastJobId,
              updated != book.lastJobId else { return false }
        return await download(bookID: bookID)
    }

    /// Converts what is missing before keeping the book. Embedded audio has nothing to convert.
    private func keepOffline(_ book: BookEntity, _ snapshot: JobSnapshot) async -> Bool {
        guard book.fileType.supportsAudioConversion, snapshot.jobId != "embedded-\(book.id)" else {
            await enqueue(snapshot)
            return true
        }
        guard case let .download(chapters) = LibraryWholeBookDownload.plan(for: snapshot) else {
            await presentUnavailable()
            return false
        }
        keep(book, snapshot, chapters)
        return true
    }

    private func ownedLiveSnapshot(for book: BookEntity) -> JobSnapshot? {
        guard let snapshot = currentSnapshot() else { return nil }
        if let jobID = book.lastJobId, snapshot.jobId == jobID { return snapshot }
        // Retained embedded audio is identified by the book itself, never by title.
        if snapshot.jobId == "embedded-\(book.id)" { return snapshot }
        if let owner = streamingOwner(), owner.bookID == book.id, owner.jobID == snapshot.jobId { return snapshot }
        return nil
    }

    nonisolated static func persistedSnapshot(jobID: String) async -> JobSnapshot? {
        await Task.detached(priority: .utility) {
            AudiobookDownloadStorage.restoredPlaybackSnapshot(
                jobId: jobID,
                conversionSnapshot: RustConversionCoordinator.persistedSnapshot(jobID: jobID))
        }.value
    }

#if os(macOS)
    static func presentUnavailable(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = L10n.string("bookDetail.download")
        alert.informativeText = L10n.string("bookDetail.downloadRequiresConversion")
        alert.addButton(withTitle: L10n.string("common.ok"))
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
#endif
}
