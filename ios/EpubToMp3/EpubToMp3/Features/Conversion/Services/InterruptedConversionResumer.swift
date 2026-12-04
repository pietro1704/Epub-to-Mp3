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
