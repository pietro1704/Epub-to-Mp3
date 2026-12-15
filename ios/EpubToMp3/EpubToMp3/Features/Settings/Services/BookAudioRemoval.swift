import Foundation

/// Owns one confirmed removal attempt per literal book identity.
@MainActor
final class BookAudioRemoval {
    private var activeBookIDs: Set<String> = []

    func remove(bookID: String, using operation: (String) async throws -> Void) async throws -> Bool {
        try Task.checkCancellation()
        guard activeBookIDs.insert(bookID).inserted else { return false }
        defer { activeBookIDs.remove(bookID) }
        try await operation(bookID)
        return true
    }

    /// The whole confirmed removal: deletes the audio and, only when the book still
    /// points at the removed job, clears its offline mark. Cancellation changes nothing.
    func removeDownload(of bookID: String, jobID: String?, in library: LibraryStore,
                        using operation: (String) async throws -> Void) async throws {
        do {
            guard try await remove(bookID: bookID, using: operation),
                  var book = library.books.first(where: { $0.id == bookID }),
                  jobID == nil || book.lastJobId == jobID else { return }
            book.cachedOffline = false
            library.update(book)
        } catch is CancellationError {}
    }
}
