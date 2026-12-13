#if os(macOS)
import AppKit
import Combine

/// A cheap identity for "the file has not been touched since it was hashed".
private struct SourceFingerprint: Equatable {
    let size: UInt64
    let modified: Date

    init?(_ file: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        self.size = size
        self.modified = modified
    }
}

@MainActor
final class MacConvertScreenController: NSViewController, NSTextFieldDelegate {
    let form = MacConversionForm()
    /// Opens the conversions list, which has no tab of its own.
    var onShowJobs: () -> Void = {}
    /// Plays the local chapter files of the finished result, the only playback entry of a manual conversion.
    var onPlayResult: (JobSnapshot) -> Void = { _ in }
    /// Plays chapters that are ready while their conversion still runs.
    var player: AudioPlayer?
    private let settings: AppSettings
    private let library: LibraryStore
    private let viewModel: ConvertViewModel
    private let resolveBookFile: (String) async throws -> URL
    /// Overrides the app-owned inbox that picked documents are copied into.
    private let inboxDirectory: URL?
    private let presentPronunciation: (String, NSViewController) -> Void
    struct ExportChoice {
        let directory: URL
        let layout: ManualConversionDelivery.Layout
        let format: ManualConversionDelivery.Format
    }
    private var observation: AnyCancellable?
    private var audioRemovalObservation: AnyCancellable?
    /// The library book whose conversion is running, and whether its audio was
    /// explicitly removed meanwhile; a removed book's job must not be recorded again.
    private var convertingBookID: String?
    private var audioRemovedDuringConversion = false
    private var selectionID = UUID()
    /// The inbox copy made for the current manual selection; removed when the
    /// selection is replaced or abandoned so picked files do not pile up.
    private var importedCopy: URL?
    /// Size and modification date seen when the source identity was last
    /// verified, so submit re-hashes the book only when the file changed.
    private var verifiedFingerprint: SourceFingerprint?
    private var conversionSelectionID: UUID?
    private var sourceError: String?
    private var resultSnapshot: JobSnapshot?
    private var shownRunChapters: [ConversionChapterProgress.Chapter] = []
    private var resultDirectory: URL?
    private let chooseExport: (() async -> ExportChoice?)?
    private let queue: ConversionQueueStore
    /// The waiting entry whose turn it is, so `submit` marks it running instead of adding another.
    private var pendingQueueEntryID: String?
    private var activeQueueAttempt: (id: String, number: Int)?
    private var deliveryMessage: String?
    private var isDelivering = false
    private(set) var selectedBookID: String?
    /// The file the form currently holds; exposed so tests can observe copy lifetime.
    var currentSelectionForTesting: URL? { viewModel.selectedFile }
    private(set) var isPreparingSource = false

    init(settings: AppSettings, library: LibraryStore, viewModel: ConvertViewModel? = nil,
         resolveBookFile: ((String) async throws -> URL)? = nil,
         inboxDirectory: URL? = nil,
         presentPronunciation: ((String, NSViewController) -> Void)? = nil,
         chooseExport: (() async -> ExportChoice?)? = nil,
         queue: ConversionQueueStore? = nil) {
        self.queue = queue ?? ConversionQueueStore()
        self.inboxDirectory = inboxDirectory
        self.chooseExport = chooseExport
        self.settings = settings
        self.library = library
        self.viewModel = viewModel ?? ConvertViewModel()
        self.resolveBookFile = resolveBookFile ?? { try await library.openBookFileAsync(id: $0, markingRead: false) }
        self.presentPronunciation = presentPronunciation ?? { BookPronunciationEditor.present(bookID: $0, on: $1) }
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("convert.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() { view = form }

    override func viewDidLoad() {
        super.viewDidLoad()
        for (button, action) in [(form.pickFile, #selector(pickFile)), (form.pronunciation, #selector(editPronunciation)),
                                 (form.submit, #selector(startConversion)), (form.addToQueue, #selector(addToQueueClicked)), (form.cancel, #selector(cancelConversion)),
                                 (form.revealResult, #selector(revealResult)), (form.playResult, #selector(playResult)), (form.history, #selector(showJobs)),
                                 (form.addToLibrary, #selector(addToLibraryClicked)),
                                 (form.exportAudio, #selector(exportClicked))] {
            button.target = self
            button.action = action
        }
        form.engine.target = self
        form.engine.action = #selector(engineChanged)
        form.silenceTrim.target = self
        form.silenceTrim.action = #selector(silenceTrimChanged)
        for button in [form.secondary, form.clearCache, form.forceReprocess] {
            button.target = self
            button.action = #selector(optionsChanged)
        }
        for field in [form.voice, form.language, form.chapters] { field.delegate = self }
        for popUp in [form.chapterScope, form.chapterFrom, form.chapterTo] {
            popUp.target = self
            popUp.action = #selector(chapterRangeChanged(_:))
        }
        viewModel.onChapterRangeChanged = { [weak self] in self?.refresh() }
        updatePreferences()
        queue.recover()
        observation = viewModel.session.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if let player = self.player { self.viewModel.session.offerReadyChapters(to: player) }
                self.refresh()
            }
        audioRemovalObservation = NotificationCenter.default.publisher(for: RustConversionOutputStore.willRemoveAudio)
            .sink { [weak self] notification in
                let bookID = notification.userInfo?["bookID"] as? String
                MainActor.assumeIsolated { self?.audioWillBeRemoved(bookID: bookID) }
            }
        refresh()
    }

    private func audioWillBeRemoved(bookID: String?) {
        guard let convertingBookID, bookID == nil || bookID == convertingBookID else { return }
        audioRemovedDuringConversion = true
        viewModel.cancel()
        refresh()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if !viewModel.isSubmitting { updatePreferences() }
        refresh()
    }

    /// Library context conversion selects the exact book, restores form defaults
    /// and starts directly. A running manual job retains its source and options.
    func selectLibraryBook(_ bookID: String, startImmediately: Bool = true) async {
        _ = view
        guard !viewModel.isSubmitting else {
            // Never drop the request silently: the running conversion keeps the form.
            sourceError = L10n.string("convert.error.busyWithAnotherBook")
            refresh()
            return
        }
        if let book = library.books.first(where: { $0.id == bookID }), !book.fileType.supportsAudioConversion {
            _ = beginSourceSelection()
            isPreparingSource = false
            sourceError = L10n.string("convert.error.unsupportedBookType")
            refresh()
            return
        }
        let request = beginSourceSelection()
        resetOptions()
        do {
            let file = try await resolveBookFile(bookID)
            let identity = try await Task.detached { try BookContentIdentity.hash(of: file) }.value
            guard selectionID == request else { return }
            try Task.checkCancellation()
            guard identity == bookID else {
                throw EmbeddedConverterError.conversionFailed(L10n.string("library.error.changedWhileOpening"))
            }
            finishSourceSelection(file: file, bookID: identity)
            if startImmediately { await submit() }
        } catch {
            failSourceSelection(error, request: request)
        }
    }

    /// Files chosen outside the library are copied before the picker relinquishes
    /// security-scoped access, then identified by content for pronunciation rules.
    func selectDocument(_ url: URL) async {
        guard !viewModel.isSubmitting else { return }
        _ = view
        let request = beginSourceSelection()
        var imported: URL?
        do {
            let inbox = inboxDirectory
            let file = try await Task.detached {
                try ConvertViewModel.importForConversion(url, baseDirectory: inbox)
            }.value
            imported = file
            let identity = try await Task.detached { try BookContentIdentity.hash(of: file) }.value
            guard selectionID == request else {
                ConvertViewModel.discardImportedCopy(file, baseDirectory: inboxDirectory)
                return
            }
            try Task.checkCancellation()
            importedCopy = file
            finishSourceSelection(file: file, bookID: identity)
        } catch {
            if let imported { ConvertViewModel.discardImportedCopy(imported, baseDirectory: inboxDirectory) }
            failSourceSelection(error, request: request)
        }
    }

    private func beginSourceSelection() -> UUID {
        if let importedCopy {
            discardUnlessQueued(importedCopy)
            self.importedCopy = nil
        }
        verifiedFingerprint = nil
        selectionID = UUID()
        isPreparingSource = true
        selectedBookID = nil
        viewModel.selectedFile = nil
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        sourceError = nil
        resultSnapshot = nil
        resultDirectory = nil
        deliveryMessage = nil
        refresh()
        return selectionID
    }

    /// A picked file has no library entry, so its queue entry remembers the inbox copy.
    private func queuePayload(for file: URL) -> [String: String] {
        var payload = viewModel.queuedChapterSelection
        if file == importedCopy { payload["file"] = file.path }
        return payload
    }

    /// Keeps the inbox copy while an unfinished queue entry still needs it.
    private func discardUnlessQueued(_ file: URL) {
        let isNeeded = queue.rows.contains {
            [.queued, .paused, .running].contains($0.state) && queue.entry($0.id)?.payload?["file"] == file.path
        }
        if !isNeeded { ConvertViewModel.discardImportedCopy(file, baseDirectory: inboxDirectory) }
    }

    private func selectQueuedFile(_ file: URL, bookID: String) async {
        let request = beginSourceSelection()
        resetOptions()
        do {
            let identity = try await Task.detached { try BookContentIdentity.hash(of: file) }.value
            guard selectionID == request else { return }
            guard identity == bookID else {
                throw EmbeddedConverterError.conversionFailed(L10n.string("library.error.changedWhileOpening"))
            }
            importedCopy = file
            finishSourceSelection(file: file, bookID: identity)
        } catch {
            failSourceSelection(error, request: request)
        }
    }

    private func finishSourceSelection(file: URL, bookID: String) {
        verifiedFingerprint = SourceFingerprint(file)
        viewModel.selectedFile = file
        selectedBookID = bookID
        isPreparingSource = false
        refresh()
    }

    private func failSourceSelection(_ error: Error, request: UUID) {
        guard selectionID == request else { return }
        isPreparingSource = false
        selectedBookID = nil
        viewModel.selectedFile = nil
        sourceError = error is CancellationError ? nil
            : AppErrorReporter.message(error, context: "Select manual conversion source")
        refresh()
    }

    func submit() async {
        guard activeQueueAttempt == nil, !isPreparingSource, !viewModel.isSubmitting, let file = viewModel.selectedFile,
              let bookID = selectedBookID else { return }
        view.window?.makeFirstResponder(nil)
        readOptions()
        let selection = selectionID
        isPreparingSource = true
        refresh()
        do {
            // The selection already hashed this exact file; hash again only if it changed.
            if let verified = verifiedFingerprint, SourceFingerprint(file) == verified {
                try Task.checkCancellation()
            } else {
                let currentIdentity = try await Task.detached { try BookContentIdentity.hash(of: file) }.value
                guard selectionID == selection else { return }
                try Task.checkCancellation()
                guard currentIdentity == bookID else {
                    throw EmbeddedConverterError.conversionFailed(L10n.string("library.error.changedWhileOpening"))
                }
            }
        } catch {
            failSourceSelection(error, request: selection)
            return
        }
        isPreparingSource = false
        conversionSelectionID = selection
        sourceError = nil
        resultSnapshot = nil
        resultDirectory = nil
        deliveryMessage = nil
        convertingBookID = bookID
        audioRemovedDuringConversion = false
        guard let entry = beginQueueEntry(bookID: bookID, file: file) else {
            convertingBookID = nil
            refresh()
            return
        }
        let attempt = entry.attempt ?? 0
        activeQueueAttempt = (entry.id, attempt)
        await viewModel.submit(recoveryJobID: entry.resumeJobID) {
            self.queue.summary.current == entry.id && (self.queue.entry(entry.id)?.attempt ?? 0) == attempt
        }
        let wasActive = queue.summary.current == entry.id && (queue.entry(entry.id)?.attempt ?? 0) == attempt
        activeQueueAttempt = nil
        finishQueueEntry(entry.id, attempt: attempt)
        let audioRemoved = audioRemovedDuringConversion
        convertingBookID = nil
        audioRemovedDuringConversion = false
        guard selectionID == selection, viewModel.selectedFile == file else { return }
        if wasActive, !audioRemoved, let result = viewModel.session.result {
            do {
                resultSnapshot = try result.snapshot()
                resultDirectory = result.outputDirectory
                if library.books.contains(where: { $0.id == bookID }) {
                    library.recordConversion(jobId: result.jobID, for: bookID)
                }
            } catch {
                sourceError = AppErrorReporter.message(error, context: "Manual conversion result")
            }
        }
        refresh()
        if wasActive { await recoverIfNeeded(file: file, bookID: bookID, selection: selection) }
        await advanceQueue()
    }

    // MARK: - Queue and history

    private func beginQueueEntry(bookID: String, file: URL) -> ConversionQueueStore.Entry? {
        let id: String
        if let pending = pendingQueueEntryID {
            id = pending
            pendingQueueEntryID = nil
        } else {
            id = UUID().uuidString
            queue.add(id: id, title: queueTitle(bookID: bookID, file: file), source: bookID,
                      payload: queuePayload(for: file))
        }
        queue.start(id)
        guard queue.summary.current == id else { return nil }
        return queue.entry(id)
    }

    private func queueTitle(bookID: String, file: URL) -> String {
        library.books.first { $0.id == bookID }?.title ?? file.deletingPathExtension().lastPathComponent
    }

    private func finishQueueEntry(_ id: String, attempt: Int) {
        let session = viewModel.session
        switch session.phase {
        case .completed:
            if let jobID = viewModel.submittedJobId { queue.complete(id, jobID: jobID, attempt: attempt) }
            else { queue.fail(id, error: viewModel.error ?? "", attempt: attempt) }
        case .cancelled: queue.cancel(id, attempt: attempt)
        default: queue.fail(id, error: viewModel.error ?? session.errorMessage ?? "", attempt: attempt)
        }
    }

    /// Starts the first waiting conversion when none runs.
    func advanceQueue() async {
        guard activeQueueAttempt == nil, !viewModel.isSubmitting, !isPreparingSource, let id = queue.summary.next,
              let entry = queue.entry(id) else { return }
        if let path = entry.payload?["file"] {
            await selectQueuedFile(URL(fileURLWithPath: path), bookID: entry.source)
        } else {
            await selectLibraryBook(entry.source, startImmediately: false)
        }
        guard selectedBookID == entry.source else {
            queue.start(id)
            queue.fail(id, error: sourceError ?? "", attempt: entry.attempt ?? 0)
            refresh()
            await advanceQueue()
            return
        }
        let selection = selectionID
        let text = try? await viewModel.queuedChapterText(entry.payload)
        guard selectionID == selection, queue.summary.next == id else { return }
        guard let text else {
            queue.start(id)
            queue.fail(id, error: L10n.string("convert.error.invalidChapterRange"), attempt: entry.attempt ?? 0)
            refresh()
            await advanceQueue()
            return
        }
        form.chapters.stringValue = text
        viewModel.chapters = form.chapters.stringValue
        pendingQueueEntryID = id
        await submit()
    }

    /// The library hands a book over: it waits behind a running conversion, else the
    /// form shows it ready to convert. Nothing starts by itself.
    func openLibraryBook(_ bookID: String) async {
        guard viewModel.isSubmitting else { return await selectLibraryBook(bookID, startImmediately: false) }
        _ = view
        let title = library.books.first { $0.id == bookID }?.title ?? bookID
        queue.add(title: title, source: bookID, payload: ["chapters": ""])
        refresh()
    }

    func addToQueue() async {
        guard !isPreparingSource, let bookID = selectedBookID, let file = viewModel.selectedFile else { return }
        readOptions()
        queue.add(title: queueTitle(bookID: bookID, file: file), source: bookID,
                  payload: queuePayload(for: file))
        refresh()
        await advanceQueue()
    }

    private func refreshQueue() {
        if let attempt = activeQueueAttempt, viewModel.session.phase == .converting,
           let percent = viewModel.session.progress?.percent, percent.isFinite {
            queue.progress(attempt.id, ratio: min(max(percent, 0), 100) / 100, attempt: attempt.number)
        }
        form.queueTitle.isHidden = queue.rows.isEmpty
        form.queueList.isHidden = queue.rows.isEmpty
        form.queueList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let queueID = ObjectIdentifier(form.queueList)
        let waiting = queue.rows.filter { $0.state == .queued || $0.state == .paused }
        for entry in queue.rows {
            let marker = entry.id == queue.summary.current ? "\u{25B6}\u{FE0E} " : ""
            let text = NSTextField(wrappingLabelWithString:
                marker + entry.title + " \u{2014} " + ConversionQueuePresentation.detail(for: entry))
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            var views: [NSView] = [text]
            if entry.state == .queued || entry.state == .paused {
                views.insert(MacConversionQueueDragHandle(entryID: entry.id, queueID: queueID), at: 0)
            }
            if let action = ConversionQueuePresentation.pauseAction(for: entry.state) {
                let button = NSButton(title: L10n.string("convert.queue." + action), target: self,
                                      action: #selector(toggleQueuePause(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(entry.id)
                button.setAccessibilityIdentifier("convert.queue." + action + "." + entry.id)
                views.append(button)
            }
            if entry.state != .running {
                let remove = NSButton(title: L10n.string("convert.queue.remove"), target: self,
                                      action: #selector(removeQueueEntry(_:)))
                remove.identifier = NSUserInterfaceItemIdentifier(entry.id)
                remove.setAccessibilityIdentifier("convert.queue.remove." + entry.id)
                remove.setAccessibilityLabel(L10n.string("convert.queue.remove") + " " + entry.title)
                views.append(remove)
            }
            let row = MacConversionQueueRow(views: views, position: waiting.firstIndex { $0.id == entry.id },
                                            queueID: queueID) { [weak self] id, position in
                self?.queue.move(id, to: position)
                self?.refresh()
            }
            row.orientation = .horizontal
            row.alignment = .firstBaseline
            form.queueList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: form.queueList.widthAnchor).isActive = true
        }
    }

    @objc private func toggleQueuePause(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let entry = queue.entry(id) else { return }
        switch entry.state {
        case .paused:
            queue.resume(id)
            Task { [weak self] in await self?.advanceQueue() }
        case .queued, .running:
            let isActive = activeQueueAttempt?.id == id
            queue.pause(id, jobID: isActive ? viewModel.session.activeJobID : nil)
            if isActive, queue.entry(id)?.state == .paused { viewModel.cancel() }
        default:
            return
        }
        refresh()
    }

    @objc private func removeQueueEntry(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, queue.entry(id)?.state != .running else { return }
        let path = queue.entry(id)?.payload?["file"]
        queue.remove(id)
        if let path, path != importedCopy?.path { discardUnlessQueued(URL(fileURLWithPath: path)) }
        refresh()
    }

    private func recoverIfNeeded(file: URL, bookID: String, selection: UUID) async {
        guard let failure = viewModel.session.failure else { return }
        let request = viewModel.session.requestID
        let isCurrent = { [weak self] in
            guard let self else { return false }
            return self.selectionID == selection && self.viewModel.selectedFile == file
                && self.viewModel.session.requestID == request && !self.viewModel.isSubmitting
                && self.isViewLoaded && self.view.window != nil
        }
        if BookLanguageUncertain.decode(failure) != nil {
            if await BookLanguagePicker.recover(failure, bookID: bookID, isCurrent: isCurrent), isCurrent() {
                await submit()
            }
        } else if TtsLanguageMismatch.decode(failure) != nil,
                  let choice = await TtsRecoveryAlert.choose(for: failure, isCurrent: isCurrent), isCurrent() {
            viewModel.recoverySelection = choice.candidate
            viewModel.recoveryLanguage = choice.language
            await submit()
        }
    }

    private func updatePreferences() {
        viewModel.inheritedPreferences = settings.ttsPreferences
        if viewModel.usesPreferences { viewModel.engine = settings.primaryEngine }
        viewModel.modelsRoot = LocalSpeechModelReadiness.ttsModelsRoot()?.path
    }

    private func resetOptions() {
        viewModel.usesPreferences = true
        viewModel.allowSecondary = false
        viewModel.voice = ""
        viewModel.language = ""
        viewModel.chapters = ""
        viewModel.clearCache = false
        viewModel.forceReprocess = false
        viewModel.silenceTrimOverride = nil
        updatePreferences()
        form.voice.stringValue = ""
        form.language.stringValue = ""
        form.chapters.stringValue = ""
        for button in [form.clearCache, form.forceReprocess] { button.state = .off }
    }

    private func readOptions() {
        viewModel.voice = form.voice.stringValue
        viewModel.language = form.language.stringValue
        viewModel.chapters = form.chapters.stringValue
        viewModel.clearCache = form.clearCache.state == .on
        viewModel.forceReprocess = form.forceReprocess.state == .on
        viewModel.allowSecondary = !viewModel.usesPreferences && form.secondary.state == .on
    }

    @objc private func chapterRangeChanged(_ sender: NSPopUpButton) {
        switch sender {
        case form.chapterScope:
            if sender.indexOfSelectedItem == 1 { viewModel.chooseChapterRange() } else { viewModel.chooseAllChapters() }
        case form.chapterFrom: viewModel.chooseChapter(from: sender.selectedItem?.tag ?? 0)
        default: viewModel.chooseChapter(to: sender.selectedItem?.tag ?? 0)
        }
        form.chapters.stringValue = viewModel.chapters
        refresh()
    }

    private func refresh() {
        guard isViewLoaded else { return }
        let busy = isPreparingSource || viewModel.isSubmitting
        form.showChapterRange(viewModel.chapterRange, enabled: !busy)
        form.fileLabel.stringValue = viewModel.selectedFile?.lastPathComponent ?? L10n.string("convert.noFilePicked")
        for control in form.editableControls { control.isEnabled = !busy }
        form.pronunciation.isEnabled = !busy && selectedBookID != nil
        form.submit.isEnabled = !busy && viewModel.selectedFile != nil
        form.submit.title = isPreparingSource ? L10n.string("convert.preparing")
            : ManualConversionPresentation.title(for: viewModel.session)
        form.cancel.isHidden = !viewModel.isSubmitting
        form.cancel.isEnabled = viewModel.isSubmitting && viewModel.session.phase != .cancelling
        form.engine.selectItem(at: viewModel.usesPreferences ? 0
            : (TtsSelection.selectableEngines.firstIndex(of: viewModel.engine).map { $0 + 1 } ?? 0))
        let canSelectSecondary = !viewModel.usesPreferences && viewModel.distinctManualSecondary != nil
        form.secondary.isEnabled = !busy && canSelectSecondary
        form.secondary.state = (viewModel.usesPreferences
            ? viewModel.inheritedPreferences?.secondary != nil : canSelectSecondary && viewModel.allowSecondary) ? .on : .off
        form.status.stringValue = ManualConversionPresentation.detail(for: viewModel.session) ?? ""
        form.failure.stringValue = sourceError ?? (conversionSelectionID == selectionID ? viewModel.error : nil) ?? ""
        form.result.stringValue = resultSnapshot.map(ConversionResultDetail.text(for:)) ?? ""
        form.playResult.isHidden = resultSnapshot?.playableChapters.isEmpty ?? true
        form.revealResult.isHidden = resultDirectory == nil
        form.silenceTrim.selectItem(at: SilenceTrim.allCases.firstIndex(of: viewModel.silenceTrim) ?? 0)
        refreshDelivery()
        refreshRunChapters()
        refreshQueue()
        form.addToQueue.isEnabled = !isPreparingSource && selectedBookID != nil
        for label in [form.status, form.failure, form.result] { label.isHidden = label.stringValue.isEmpty }
    }

    private func refreshRunChapters() {
        let chapters = viewModel.session.chapterProgress?.chapters ?? []
        form.chapterList.isHidden = chapters.isEmpty
        guard chapters != shownRunChapters else { return }
        shownRunChapters = chapters
        for view in form.chapterList.arrangedSubviews { view.removeFromSuperview() }
        for chapter in chapters {
            let title = [chapter.title, chapter.stateLabel].compactMap { $0 }.joined(separator: " — ")
            let button = NSButton(title: title, target: self, action: #selector(playRunChapter(_:)))
            button.bezelStyle = .inline
            button.image = NSImage(systemSymbolName: chapter.playable ? "play.circle.fill" : "circle.dashed",
                                   accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.lineBreakMode = .byTruncatingTail
            button.isEnabled = chapter.playable
            button.tag = chapter.index
            button.setAccessibilityIdentifier("convert.chapter.\(chapter.index)")
            form.chapterList.addArrangedSubview(button)
        }
    }

    /// Plays a finished chapter; the conversion keeps running.
    @objc private func playRunChapter(_ sender: NSButton) {
        guard let player, let playback = viewModel.session.playback(startingAt: sender.tag) else { return }
        player.play(snapshot: playback.snapshot, startingAt: playback.position, restoreAutoplay: false)
        player.resume()
    }

    /// The finished result of the current selection, when there is one to deliver.
    private var deliverable: (snapshot: JobSnapshot, source: URL, bookID: String)? {
        guard let resultSnapshot, let source = viewModel.selectedFile, let bookID = selectedBookID else { return nil }
        return (resultSnapshot, source, bookID)
    }

    private func audiobook() -> ManualConversionDelivery.Audiobook? {
        guard let deliverable else { return nil }
        return ManualConversionDelivery.audiobook(from: deliverable.snapshot,
            libraryBook: library.books.first { $0.id == deliverable.bookID }, source: deliverable.source)
    }

    private func refreshDelivery() {
        let deliverable = deliverable
        let hasAudio = audiobook() != nil
        form.addToLibrary.isHidden = deliverable.map { value in
            library.books.contains { $0.id == value.bookID }
        } ?? true
        form.addToLibrary.isEnabled = !isDelivering
        form.exportAudio.isHidden = deliverable == nil
        form.exportAudio.isEnabled = hasAudio && !isDelivering
        form.delivery.stringValue = deliverable == nil ? "" : deliveryMessage
            ?? (hasAudio ? "" : L10n.string("convert.export.needsPiper"))
        form.delivery.isHidden = form.delivery.stringValue.isEmpty
    }

    func addResultToLibrary() async {
        guard !isDelivering, let deliverable, let jobID = viewModel.session.result?.jobID else { return }
        let selection = selectionID
        isDelivering = true
        refresh()
        var message: String
        do {
            try await ManualConversionDelivery.addToLibrary(source: deliverable.source, jobID: jobID, library: library)
            message = L10n.string("convert.addedToLibrary")
        } catch {
            message = AppErrorReporter.message(error, context: "Add converted book to library")
        }
        isDelivering = false
        if selection == selectionID { deliveryMessage = message }
        refresh()
    }

    func exportResult() async {
        guard !isDelivering, let book = audiobook() else { return }
        let selection = selectionID
        isDelivering = true
        refresh()
        var message: String?
        if let choice = await (chooseExport ?? presentExportPanel)() {
            if selection == selectionID {
                deliveryMessage = L10n.string("convert.export.running")
                refresh()
            }
            let accessing = choice.directory.startAccessingSecurityScopedResource()
            defer { if accessing { choice.directory.stopAccessingSecurityScopedResource() } }
            do {
                let files = try await ManualConversionDelivery.export(
                    book, layout: choice.layout, format: choice.format, to: choice.directory)
                message = ManualConversionDelivery.doneMessage(fileCount: files.count)
            } catch {
                message = L10n.string("convert.export.failed") + " "
                    + AppErrorReporter.message(error, context: "Export converted audio")
            }
        }
        isDelivering = false
        if selection == selectionID { deliveryMessage = message }
        refresh()
    }

    /// Folder, layout and format are all chosen in the system folder panel.
    private func presentExportPanel() async -> ExportChoice? {
        guard let window = view.window else { return nil }
        let options = MacExportOptionsView()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.string("convert.export")
        panel.message = L10n.string("convert.export.chooseFolder")
        panel.accessoryView = options
        panel.isAccessoryViewDisclosed = true
        guard await panel.beginSheetModal(for: window) == .OK, let directory = panel.url else { return nil }
        return ExportChoice(directory: directory, layout: options.selectedLayout, format: options.selectedFormat)
    }

    @objc private func addToLibraryClicked() { Task { [weak self] in await self?.addResultToLibrary() } }
    @objc private func exportClicked() { Task { [weak self] in await self?.exportResult() } }

    @objc private func showJobs() { onShowJobs() }
    @objc private func pickFile() {
        guard !viewModel.isSubmitting, !isPreparingSource, let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = SupportedImportTypes.all
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let file = panel.url else { return }
            Task { @MainActor in await self?.selectDocument(file) }
        }
    }

    @objc private func editPronunciation() {
        guard !isPreparingSource, !viewModel.isSubmitting, let bookID = selectedBookID else { return }
        presentPronunciation(bookID, self)
    }

    @objc private func addToQueueClicked() { Task { [weak self] in await self?.addToQueue() } }
    @objc private func startConversion() { Task { [weak self] in await self?.submit() } }
    @objc private func cancelConversion() { viewModel.cancel(); refresh() }
    @objc private func playResult() {
        guard let resultSnapshot, !resultSnapshot.playableChapters.isEmpty else { return }
        onPlayResult(resultSnapshot)
    }

    @objc private func revealResult() {
        guard let resultDirectory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([resultDirectory])
    }

    @objc private func engineChanged() {
        viewModel.usesPreferences = form.engine.indexOfSelectedItem == 0
        if !viewModel.usesPreferences {
            viewModel.engine = TtsSelection.selectableEngines[form.engine.indexOfSelectedItem - 1]
        }
        viewModel.allowSecondary = false
        refresh()
    }

    @objc private func silenceTrimChanged() {
        viewModel.silenceTrimOverride = SilenceTrim.allCases[form.silenceTrim.indexOfSelectedItem]
        refresh()
    }

    @objc private func optionsChanged() { readOptions(); refresh() }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === form.voice, viewModel.usesPreferences {
            viewModel.engine = viewModel.inheritedPreferences?.primary.engine ?? settings.primaryEngine
            viewModel.usesPreferences = false
            viewModel.allowSecondary = false
            form.secondary.state = .off
        }
        readOptions()
        refresh()
    }
}
#endif
