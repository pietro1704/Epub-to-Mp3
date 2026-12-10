#if os(iOS)
import UIKit
import UniformTypeIdentifiers

extension ConvertScreenController {
    // MARK: - Delivery of a finished conversion

    /// Reads what the finished job can be delivered as; a source already in the library
    /// gets the audio linked, as on the Mac.
    func prepareDelivery(source: URL) async {
        guard let result = viewModel.session.result, delivery.jobID != result.jobID,
              let snapshot = try? result.snapshot() else { return }
        guard let sourceID = try? await Task.detached(operation: {
            try ConvertViewModel.sourceIdentity(of: source)
        }).value, viewModel.submittedJobId == result.jobID else { return }
        delivery = ConvertDeliveryState(jobID: result.jobID, source: source, sourceID: sourceID, snapshot: snapshot)
        if library.books.contains(where: { $0.id == sourceID }) {
            library.recordConversion(jobId: result.jobID, for: sourceID)
        }
        reloadData()
    }

    func addResultToLibrary() {
        guard !delivery.isBusy, let jobID = delivery.jobID, let source = delivery.source else { return }
        delivery.isBusy = true
        reloadData()
        Task { [weak self] in
            guard let self else { return }
            let message: String
            do {
                try await ManualConversionDelivery.addToLibrary(source: source, jobID: jobID, library: self.library)
                message = L10n.string("convert.addedToLibrary")
            } catch {
                message = AppErrorReporter.message(error, context: "Add converted book to library")
            }
            self.finishDelivery(jobID: jobID, message: message)
        }
    }

    func finishDelivery(jobID: String, message: String?) {
        guard delivery.jobID == jobID else { return }
        delivery.isBusy = false
        delivery.message = message
        reloadData()
    }

    /// Layout, then format; the destination is chosen in Files after the files are written.
    func chooseExport(from rect: CGRect) {
        guard !delivery.isBusy, delivery.audiobook(library: library) != nil else { return }
        let layouts = ManualConversionDelivery.Layout.allCases.map { layout in
            (L10n.string(layout.titleKey), { [weak self] in self?.chooseExportFormat(layout, from: rect) ?? () })
        }
        presentChoices(title: L10n.string("convert.export.layout"), choices: layouts, from: rect)
    }

    func chooseExportFormat(_ layout: ManualConversionDelivery.Layout, from rect: CGRect) {
        let formats = ManualConversionDelivery.Format.allCases.map { format in
            (format.title, { [weak self] in self?.export(layout: layout, format: format) ?? () })
        }
        presentChoices(title: L10n.string("convert.export.format"), choices: formats, from: rect)
    }

    func presentChoices(title: String, choices: [(String, () -> Void)], from rect: CGRect) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for (name, run) in choices {
            sheet.addAction(UIAlertAction(title: name, style: .default) { _ in run() })
        }
        sheet.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = tableView
        sheet.popoverPresentationController?.sourceRect = rect
        present(sheet, animated: true)
    }

    func export(layout: ManualConversionDelivery.Layout, format: ManualConversionDelivery.Format) {
        guard !delivery.isBusy, let jobID = delivery.jobID,
              let book = delivery.audiobook(library: library) else { return }
        delivery.isBusy = true
        delivery.message = L10n.string("convert.export.running")
        reloadData()
        Task { [weak self] in
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("ManualExportShare-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                let files = try await ManualConversionDelivery.export(book, layout: layout, format: format, to: staging)
                guard let self, self.delivery.jobID == jobID, self.view.window != nil else {
                    try? FileManager.default.removeItem(at: staging)
                    self?.finishDelivery(jobID: jobID, message: nil)
                    return
                }
                let picker = UIDocumentPickerViewController(forExporting: files, asCopy: true)
                picker.delegate = self
                self.exportPicker = picker
                self.exportStaging = staging
                self.present(picker, animated: true)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                self?.finishDelivery(jobID: jobID, message: L10n.string("convert.export.failed") + " "
                    + AppErrorReporter.message(error, context: "Export converted audio"))
            }
        }
    }

    func finishExport(savedFiles: Int?) {
        if let exportStaging { try? FileManager.default.removeItem(at: exportStaging) }
        exportStaging = nil
        exportPicker = nil
        guard let jobID = delivery.jobID else { return }
        finishDelivery(jobID: jobID, message: savedFiles.map(ManualConversionDelivery.doneMessage(fileCount:)))
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if controller === exportPicker { finishExport(savedFiles: nil) }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if controller === exportPicker { return finishExport(savedFiles: urls.count) }
        guard let url = urls.first else { return }
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        viewModel.selectedFile = url
        currentBookID = nil
        reloadData()
    }
}
#endif
