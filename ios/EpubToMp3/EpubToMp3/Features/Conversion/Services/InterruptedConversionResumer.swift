import Foundation

/// Continues a conversion the system ended with the process (jetsam, crash, termination in the background).
///
/// The user never cancelled it, so it is not left abandoned: at the next launch the job resumes from Rust's
/// verified chapter checkpoint (`recoveryJobID`). A cancellation or a reported failure is never resumed here.
@MainActor
final class InterruptedConversionResumer {
    /// A job that keeps ending the process must not crash-loop the app.
    static let maximumAutomaticResumes = 3

    typealias Run = @MainActor (_ bookID: String, _ options: ConversionOptions) async -> Void

    private let store: BookConversionRecoveryStore
    private let isConverting: @MainActor (String) -> Bool
    private let run: Run
    private var started = false

    init(store: BookConversionRecoveryStore = .shared,
         isConverting: @escaping @MainActor (String) -> Bool = { _ in false },
         run: @escaping Run) {
        self.store = store
        self.isConverting = isConverting
        self.run = run
    }

    /// Once per launch. Returns the books it resumed.
    @discardableResult
    func resumeOnce() async -> [String] {
        guard !started else { return [] }
        started = true
        var resumed: [String] = []
        for abandoned in await store.abandonedBooks() where abandoned.resumeCount < Self.maximumAutomaticResumes {
            guard !isConverting(abandoned.bookID),
                  let record = try? await store.pending(bookID: abandoned.bookID) else { continue }
            resumed.append(abandoned.bookID)
            await run(abandoned.bookID, record.resumeOptions)
        }
        return resumed
    }
}

/// Library "Download" of a book whose conversion was cancelled or failed: continues it from Rust's verified
/// chapter checkpoint. Only an explicit request does this; the launch resume above never does.
@MainActor
struct CancelledConversionResume {
    /// Books being continued, so a second tap does not start another job.
    private static var running: Set<String> = []

    var store: BookConversionRecoveryStore = .shared
    let run: @MainActor (_ bookID: String, _ options: ConversionOptions) async throws -> Void
    let onError: @MainActor (Error) -> Void

    /// Returns false when the book has nothing to continue.
    func resume(bookID: String) async -> Bool {
        guard !Self.running.contains(bookID) else { return true }
        Self.running.insert(bookID)
        defer { Self.running.remove(bookID) }
        guard let record = try? await store.pending(bookID: bookID) else { return false }
        do {
            try await run(bookID, record.resumeOptions)
        } catch is CancellationError {
        } catch {
            onError(error)
        }
        return true
    }

    /// Converts a library book and records the job on it.
    static func convert(bookID: String, options: ConversionOptions, library: LibraryStore) async throws {
        let file = try await library.openBookFileAsync(id: bookID, markingRead: false)
        let accessing = file.startAccessingSecurityScopedResource()
        defer { if accessing { file.stopAccessingSecurityScopedResource() } }
        let result = try await RustConversionCoordinator().convert(
            bookURL: file, jobID: UUID().uuidString, options: options)
        library.recordConversion(jobId: result.jobID, for: bookID)
    }
}
