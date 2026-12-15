import Foundation

/// Runs the conversion queue on Mac, iPhone and iPad: the active attempt, its progress and end,
/// pause, and the retry after a language or voice refusal. Each screen only picks the source
/// file and draws; the queue rules themselves stay in Rust.
@MainActor
final class ConversionQueueRunner {
    struct Attempt: Equatable {
        let id: String
        let number: Int
    }

    private let queue: ConversionQueueStore
    private let viewModel: ConvertViewModel
    private(set) var active: Attempt?

    init(queue: ConversionQueueStore, viewModel: ConvertViewModel) {
        self.queue = queue
        self.viewModel = viewModel
    }

    /// The first waiting conversion, when nothing runs.
    var next: ConversionQueueStore.Entry? {
        guard active == nil, !viewModel.isSubmitting, let id = queue.summary.next else { return nil }
        return queue.entry(id)
    }

    /// Starts a waiting entry; nil when the queue refuses (another one runs).
    func start(_ id: String) -> ConversionQueueStore.Entry? {
        queue.start(id)
        guard queue.summary.current == id, let entry = queue.entry(id) else { return nil }
        active = Attempt(id: id, number: entry.attempt ?? 0)
        return entry
    }

    /// False once the queue paused, cancelled or restarted that attempt.
    func isCurrent(_ attempt: Attempt) -> Bool {
        queue.summary.current == attempt.id && (queue.entry(attempt.id)?.attempt ?? 0) == attempt.number
    }

    /// A waiting entry that cannot start goes to the history with the reason.
    func reject(_ entry: ConversionQueueStore.Entry, reason: String) {
        queue.start(entry.id)
        queue.fail(entry.id, error: reason, attempt: entry.attempt ?? 0)
    }

    func reportProgress() {
        guard let active, viewModel.session.phase == .converting,
              let percent = viewModel.session.progress?.percent, percent.isFinite else { return }
        queue.progress(active.id, ratio: min(max(percent, 0), 100) / 100, attempt: active.number)
    }

    /// The task stopped on purpose: the queue already holds its state.
    func release() { active = nil }

    /// Records how the session ended. True when that attempt was still the running one.
    @discardableResult
    func finish(_ attempt: Attempt) -> Bool {
        let wasCurrent = isCurrent(attempt)
        active = nil
        let session = viewModel.session
        queue.finish(attempt.id, attempt: attempt.number, phase: session.phase, jobID: viewModel.submittedJobId,
                     error: viewModel.error ?? session.errorMessage ?? "")
        return wasCurrent
    }

    /// Pauses or resumes an entry; `cancel` stops the job of the entry that was running.
    /// False for an entry in the history.
    @discardableResult
    func togglePause(_ id: String, cancel: () -> Void) -> Bool {
        guard let entry = queue.entry(id) else { return false }
        switch entry.state {
        case .paused:
            queue.resume(id)
        case .running, .queued:
            let isActive = active?.id == id
            queue.pause(id, jobID: isActive ? viewModel.session.activeJobID : nil)
            if isActive, queue.entry(id)?.state == .paused { cancel() }
        case .completed, .cancelled, .failed:
            return false
        }
        return true
    }

    /// Asks for the book language or another voice after a refusal. True means submit again.
    func recover(bookID: () async throws -> String, isCurrent: @escaping () -> Bool) async -> Bool {
        guard let failure = viewModel.session.failure else { return false }
        if BookLanguageUncertain.decode(failure) != nil {
            do {
                return await BookLanguagePicker.recover(failure, bookID: try await bookID(), isCurrent: isCurrent)
                    && isCurrent()
            } catch {
                _ = AppErrorReporter.message(error, context: "Identify conversion source")
                return false
            }
        }
        guard TtsLanguageMismatch.decode(failure) != nil,
              let choice = await TtsRecoveryAlert.choose(for: failure, isCurrent: isCurrent),
              isCurrent() else { return false }
        viewModel.recoverySelection = choice.candidate
        viewModel.recoveryLanguage = choice.language
        return true
    }
}
