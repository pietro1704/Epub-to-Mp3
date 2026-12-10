#if os(iOS)
import UIKit
import UniformTypeIdentifiers

extension ConvertScreenController {
    /// The form's conversion waits behind the running one, or starts when nothing runs.
    func addToQueue() {
        guard enqueueForm() else { return }
        startNextIfIdle()
        reloadData()
    }

    @discardableResult
    func enqueueForm() -> Bool {
        guard let file = viewModel.selectedFile else { return false }
        queue.add(
            title: queueTitle(for: file),
            source: file.path,
            payload: viewModel.queuedChapterSelection.merging(["bookID": currentBookID ?? ""]) { _, bookID in bookID }
        )
        return true
    }

    func queueTitle(for file: URL) -> String {
        if let id = currentBookID, let book = library.books.first(where: { $0.id == id }) {
            return book.title
        }
        return file.deletingPathExtension().lastPathComponent
    }

    func syncQueueProgress() {
        guard let id = queueEntryID, let percent = viewModel.session.progress?.percent, percent.isFinite,
              viewModel.session.phase == .converting else { return }
        queue.progress(id, ratio: min(max(percent, 0), 100) / 100)
    }

    func finishQueueEntry(_ id: String) {
        let session = viewModel.session
        switch session.phase {
        case .completed:
            if let jobID = viewModel.submittedJobId { queue.complete(id, jobID: jobID) }
            else { queue.fail(id, error: viewModel.error ?? "") }
        case .cancelled:
            queue.cancel(id)
        default:
            queue.fail(id, error: viewModel.error ?? session.errorMessage ?? "")
        }
    }

    /// Starts the first waiting conversion when none runs; the form shows what converts.
    func startNextIfIdle() {
        guard queueEntryID == nil, !viewModel.isSubmitting,
              let id = queue.summary.next, let entry = queue.entry(id) else { return }
        queueEntryID = id
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        viewModel.selectedFile = URL(fileURLWithPath: entry.source)
        currentBookID = entry.payload?["bookID"].flatMap { $0.isEmpty ? nil : $0 }
        queue.start(id)
        run(entryID: id, payload: entry.payload)
    }

    func submit() {
        guard viewModel.selectedFile != nil, !viewModel.isSubmitting, queueEntryID == nil else { return }
        guard enqueueForm() else { return }
        startNextIfIdle()
        reloadData()
    }

    func run(entryID: String, payload: [String: String]?) {
        view.endEditing(true)
        Task { [weak self] in
            guard let self else { return }
            let converted = self.viewModel.selectedFile
            let bookID = self.currentBookID
            do {
                let chapters = try await self.viewModel.queuedChapterText(payload)
                if self.viewModel.selectedFile == converted {
                    self.viewModel.chapters = chapters
                    await self.viewModel.submit(player: self.player)
                } else {
                    self.viewModel.session.reportValidationFailure(L10n.string("library.error.changedWhileOpening"))
                }
            } catch {
                self.viewModel.session.reportValidationFailure(L10n.string("convert.error.invalidChapterRange"))
            }
            self.finishQueueEntry(entryID)
            self.queueEntryID = nil
            if let jobId = self.viewModel.submittedJobId, let bookID {
                self.library.recordConversion(jobId: jobId, for: bookID)
            }
            self.reloadData()
            if let converted { await self.prepareDelivery(source: converted) }
            if let failure = self.viewModel.session.failure, BookLanguageUncertain.decode(failure) != nil,
               let file = self.viewModel.selectedFile {
                let requestID = self.viewModel.session.requestID
                do {
                    let bookID = try await Task.detached { try ConvertViewModel.sourceIdentity(of: file) }.value
                    let recovered = await BookLanguagePicker.recover(failure, bookID: bookID, isCurrent: { [weak self] in
                        guard let self else { return false }
                        return self.navigationController?.topViewController === self
                            && self.viewModel.selectedFile == file && self.viewModel.session.requestID == requestID && !self.viewModel.isSubmitting
                    })
                    if recovered { self.submit() }
                } catch { _ = AppErrorReporter.message(error, context: "Identify conversion source") }
            } else if let failure = self.viewModel.session.failure, TtsLanguageMismatch.decode(failure) != nil {
                let file = self.viewModel.selectedFile
                let requestID = self.viewModel.session.requestID
                let choice = await TtsRecoveryAlert.choose(for: failure, isCurrent: { [weak self] in
                    guard let self else { return false }
                    return self.navigationController?.topViewController === self
                        && self.viewModel.selectedFile == file && self.viewModel.session.requestID == requestID && !self.viewModel.isSubmitting
                })
                if let choice {
                    self.viewModel.recoverySelection = choice.candidate
                    self.viewModel.recoveryLanguage = choice.language
                    self.submit()
                }
            }
            self.startNextIfIdle()
        }
    }
}
#endif
