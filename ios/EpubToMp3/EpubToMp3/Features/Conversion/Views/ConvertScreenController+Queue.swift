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
        queue.progress(id, ratio: min(max(percent, 0), 100) / 100, attempt: queueAttempt)
    }

    func finishQueueEntry(_ id: String, attempt: Int) {
        let session = viewModel.session
        switch session.phase {
        case .completed:
            if let jobID = viewModel.submittedJobId { queue.complete(id, jobID: jobID, attempt: attempt) }
            else { queue.fail(id, error: viewModel.error ?? "", attempt: attempt) }
        case .cancelled:
            queue.cancel(id, attempt: attempt)
        default:
            queue.fail(id, error: viewModel.error ?? session.errorMessage ?? "", attempt: attempt)
        }
    }

    /// Starts the first waiting conversion when none runs; the form shows what converts.
    func startNextIfIdle() {
        guard queueEntryID == nil, !viewModel.isSubmitting,
              let id = queue.summary.next, let entry = queue.entry(id) else { return }
        queue.start(id)
        guard queue.summary.current == id else { return }
        queueEntryID = id
        queueAttempt = entry.attempt ?? 0
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        viewModel.selectedFile = URL(fileURLWithPath: entry.source)
        currentBookID = entry.payload?["bookID"].flatMap { $0.isEmpty ? nil : $0 }
        run(entryID: id, attempt: queueAttempt, payload: entry.payload, recoveryJobID: entry.resumeJobID)
    }

    func submit() {
        guard viewModel.selectedFile != nil, !viewModel.isSubmitting, queueEntryID == nil else { return }
        guard enqueueForm() else { return }
        startNextIfIdle()
        reloadData()
    }

    func run(entryID: String, attempt: Int, payload: [String: String]?, recoveryJobID: String?) {
        view.endEditing(true)
        queueRunTask = Task { [weak self] in
            guard let self else { return }
            let converted = self.viewModel.selectedFile
            let bookID = self.currentBookID
            do {
                let chapters = try await self.viewModel.queuedChapterText(payload)
                try Task.checkCancellation()
                if self.viewModel.selectedFile == converted {
                    self.viewModel.chapters = chapters
                    await self.viewModel.submit(player: self.player, recoveryJobID: recoveryJobID)
                } else {
                    self.viewModel.session.reportValidationFailure(L10n.string("library.error.changedWhileOpening"))
                }
            } catch is CancellationError {
                // The queue reducer already owns the paused or cancelled state.
            } catch {
                self.viewModel.session.reportValidationFailure(L10n.string("convert.error.invalidChapterRange"))
            }
            self.queueEntryID = nil
            self.queueRunTask = nil
            guard !Task.isCancelled else {
                self.reloadData()
                self.startNextIfIdle()
                return
            }
            self.finishQueueEntry(entryID, attempt: attempt)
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
    func queuePlaybackActionTitle(for entry: ConversionQueueStore.Entry) -> String? {
        ConversionQueuePresentation.pauseAction(for: entry.state).map { L10n.string("convert.queue." + $0) }
    }

    @discardableResult
    func toggleQueuePause(id: String) -> Bool {
        guard let entry = queue.entry(id) else { return false }
        switch entry.state {
        case .paused:
            queue.resume(id)
        case .running, .queued:
            let jobID = queueEntryID == id ? viewModel.session.activeJobID : nil
            queue.pause(id, jobID: jobID)
            if queue.entry(id)?.state == .paused, queueEntryID == id {
                queueRunTask?.cancel()
                viewModel.cancel()
            }
        case .completed, .cancelled, .failed:
            return false
        }
        startNextIfIdle()
        reloadData()
        return queue.entry(id)?.state != entry.state
    }
}

extension ConvertScreenController: UITableViewDragDelegate, UITableViewDropDelegate {
    private var movableQueueRows: [ConversionQueueStore.Entry] {
        queue.rows.filter { $0.state == .queued || $0.state == .paused }
    }

    func tableView(_ tableView: UITableView, itemsForBeginning session: UIDragSession,
                   at indexPath: IndexPath) -> [UIDragItem] {
        guard Section(rawValue: indexPath.section) == .queue,
              queue.rows.indices.contains(indexPath.row) else { return [] }
        let entry = queue.rows[indexPath.row]
        guard movableQueueRows.contains(where: { $0.id == entry.id }) else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider(object: entry.title as NSString))
        item.localObject = entry.id
        return [item]
    }

    func tableView(_ tableView: UITableView, dragSessionDidEnd session: UIDragSession) {
        reloadData()
    }

    func tableView(_ tableView: UITableView, dropSessionDidUpdate session: UIDropSession,
                   withDestinationIndexPath destination: IndexPath?) -> UITableViewDropProposal {
        guard session.localDragSession != nil, destination?.section == Section.queue.rawValue else {
            return UITableViewDropProposal(operation: .forbidden)
        }
        return UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
        guard coordinator.proposal.operation == .move,
              let destination = coordinator.destinationIndexPath,
              destination.section == Section.queue.rawValue,
              let item = coordinator.items.first,
              let id = item.dragItem.localObject as? String,
              movableQueueRows.contains(where: { $0.id == id }) else { return }
        let runningRows = queue.summary.current == nil ? 0 : 1
        queue.move(id, to: max(0, destination.row - runningRows))
        guard let row = queue.rows.firstIndex(where: { $0.id == id }) else { return }
        tableView.reloadSections(IndexSet(integer: Section.queue.rawValue), with: .none)
        coordinator.drop(item.dragItem, toRowAt: IndexPath(row: row, section: destination.section))
    }
}
#endif
