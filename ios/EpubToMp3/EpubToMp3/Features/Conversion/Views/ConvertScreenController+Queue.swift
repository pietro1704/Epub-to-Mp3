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

    /// Starts the first waiting conversion when none runs; the form shows what converts.
    func startNextIfIdle() {
        guard let next = runner.next, let entry = runner.start(next.id) else { return }
        let id = entry.id
        let attempt = entry.attempt ?? 0
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        viewModel.selectedFile = URL(fileURLWithPath: entry.source)
        currentBookID = entry.payload?["bookID"].flatMap { $0.isEmpty ? nil : $0 }
        run(entryID: id, attempt: attempt, payload: entry.payload, recoveryJobID: entry.resumeJobID)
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
            self.queueRunTask = nil
            guard !Task.isCancelled else {
                self.runner.release()
                self.reloadData()
                self.startNextIfIdle()
                return
            }
            self.runner.finish(.init(id: entryID, number: attempt))
            if let jobId = self.viewModel.submittedJobId, let bookID {
                self.library.recordConversion(jobId: jobId, for: bookID)
            }
            self.reloadData()
            if let converted { await self.prepareDelivery(source: converted) }
            let file = self.viewModel.selectedFile
            let requestID = self.viewModel.session.requestID
            if let file, await self.runner.recover(
                bookID: { try await Task.detached { try ConvertViewModel.sourceIdentity(of: file) }.value },
                isCurrent: { [weak self] in
                    guard let self else { return false }
                    return self.navigationController?.topViewController === self
                        && self.viewModel.selectedFile == file && self.viewModel.session.requestID == requestID
                        && !self.viewModel.isSubmitting
                }) { self.submit() }
            self.startNextIfIdle()
        }
    }
    func queuePlaybackActionTitle(for entry: ConversionQueueStore.Entry) -> String? {
        ConversionQueuePresentation.pauseAction(for: entry.state).map { L10n.string("convert.queue." + $0) }
    }

    @discardableResult
    func toggleQueuePause(id: String) -> Bool {
        let before = queue.entry(id)?.state
        let toggled = runner.togglePause(id) {
            queueRunTask?.cancel()
            viewModel.cancel()
        }
        guard toggled else { return false }
        startNextIfIdle()
        reloadData()
        return queue.entry(id)?.state != before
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
