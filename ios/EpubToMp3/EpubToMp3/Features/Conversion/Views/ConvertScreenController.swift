#if os(iOS)
import Combine
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ConvertScreenController: UITableViewController, UIDocumentPickerDelegate {
    enum Section: Int, CaseIterable {
        case file
        case engine
        case chapters
        case flags
        case result
        case action
        case runChapters
        case queue
    }

    let miniPlayerClearance = MiniPlayerScrollClearance()
    let settings: AppSettings
    let library: LibraryStore
    let player: AudioPlayer
    let playbackClock: PlaybackClock
    let preselectedFileURL: URL?
    /// The library book the form holds, so a finished conversion is linked to it.
    var currentBookID: String?
    let queue: ConversionQueueStore
    /// The queue entry whose conversion is running now.
    lazy var runner = ConversionQueueRunner(queue: queue, viewModel: viewModel)
    var queueEntryID: String? { runner.active?.id }
    var queueRunTask: Task<Void, Never>?
    let viewModel: ConvertViewModel
    var submissionObserver: AnyCancellable?
    var delivery = ConvertDeliveryState()
    weak var exportPicker: UIDocumentPickerViewController?
    var exportStaging: URL?

    static let acceptedTypes: [UTType] = SupportedImportTypes.all

    /// Library downloads reuse the existing conversion form with the source
    /// already selected. The standalone Convert tab keeps its document picker.
    init(
        settings: AppSettings,
        library: LibraryStore,
        player: AudioPlayer,
        playbackClock: PlaybackClock,
        preselectedFileURL: URL? = nil,
        preselectedBookID: String? = nil,
        viewModel: ConvertViewModel? = nil,
        queue: ConversionQueueStore? = nil
    ) {
        self.settings = settings
        self.library = library
        self.player = player
        self.playbackClock = playbackClock
        self.preselectedFileURL = preselectedFileURL
        self.currentBookID = preselectedBookID
        self.queue = queue ?? ConversionQueueStore()
        self.viewModel = viewModel ?? ConvertViewModel()
        super.init(style: .insetGrouped)
        title = L10n.string("convert.title")
        tabBarItem = UITabBarItem(
            title: L10n.string("convert.title"),
            image: UIImage(systemName: "wand.and.stars"),
            tag: 0
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        miniPlayerClearance.updateForShell(self)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        viewModel.inheritedPreferences = settings.ttsPreferences
        if viewModel.usesPreferences { viewModel.engine = settings.primaryEngine }
        viewModel.modelsRoot = LocalSpeechModelReadiness.ttsModelsRoot()?.path
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.accessibilityLabel = L10n.string("convert.title")
        tableView.dragDelegate = self
        tableView.dropDelegate = self
        tableView.dragInteractionEnabled = true
        if let preselectedFileURL {
            viewModel.selectedFile = preselectedFileURL
        }
        queue.recover()
        tableView.register(IOSContentCell.self, forCellReuseIdentifier: "Cell")
        tableView.register(IOSInlineTextFieldCell.self, forCellReuseIdentifier: "TextField")
        tableView.register(IOSSwitchCell.self, forCellReuseIdentifier: "Switch")
        tableView.register(IOSMenuPickerCell.self, forCellReuseIdentifier: "MenuPicker")
        viewModel.onChapterRangeChanged = { [weak self] in self?.syncChapterRows(includingText: false) }
        tableView.register(IOSContentCell.self, forCellReuseIdentifier: "SilenceTrim")
        submissionObserver = viewModel.session.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.runner.reportProgress()
                self.viewModel.session.offerReadyChapters(to: self.player)
                if !self.tableView.hasActiveDrag, !self.tableView.hasActiveDrop { self.reloadData() }
            }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewModel.inheritedPreferences = settings.ttsPreferences
        if viewModel.usesPreferences { viewModel.engine = settings.primaryEngine }
        viewModel.modelsRoot = LocalSpeechModelReadiness.ttsModelsRoot()?.path
        tableView.reloadSections(IndexSet([Section.engine.rawValue, Section.flags.rawValue]), with: .none)
    }

    func refreshFromStores() {
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let section = Section(rawValue: section) else { return 0 }
        switch section {
        case .file:
            return 2
        case .engine:
            return 4
        case .chapters:
            return chapterRows.count
        case .flags:
            return Self.silenceTrimFlagRow + 1
        case .result:
            return resultRows.count
        case .action:
            return viewModel.isSubmitting ? 3 : 2
        case .runChapters:
            return runChapters.count
        case .queue:
            return queue.rows.count
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let section = Section(rawValue: section) else { return nil }
        switch section {
        case .file: return L10n.string("convert.file")
        case .engine: return L10n.string("convert.engine")
        case .chapters: return L10n.string("convert.chapters")
        case .flags: return L10n.string("convert.flags")
        case .result:
            return (viewModel.submittedJobId != nil || viewModel.error != nil) ? L10n.string("jobDetail.title") : nil
        case .action: return nil
        case .runChapters: return runChapters.isEmpty ? nil : L10n.string("player.chapters")
        case .queue: return queue.rows.isEmpty ? nil : L10n.string("convert.history")
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let section = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        let cell: UITableViewCell
        switch section {
        case .file:
            cell = fileCell(for: indexPath)
        case .engine:
            cell = engineCell(for: indexPath)
        case .chapters:
            cell = chaptersCell(for: indexPath)
        case .flags:
            cell = flagCell(for: indexPath)
        case .result:
            cell = resultCell(for: indexPath)
        case .action:
            cell = actionCell(for: indexPath)
        case .runChapters:
            cell = runChapterCell(for: indexPath)
        case .queue:
            cell = queueCell(for: indexPath)
        }
        switch section {
        case .engine, .flags:
            cell.isUserInteractionEnabled = !viewModel.isSubmitting
        case .file, .chapters:
            // The next conversion can be prepared while one runs.
            cell.isUserInteractionEnabled = true
        case .result, .action, .runChapters, .queue:
            cell.isUserInteractionEnabled = true
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        defer { tableView.deselectRow(at: indexPath, animated: true) }
        guard let section = Section(rawValue: indexPath.section) else { return }
        if viewModel.isSubmitting, section != .action, section != .result, section != .runChapters,
           section != .file { return }
        switch section {
        case .file:
            if indexPath.row == 1 {
                presentPicker()
            }
        case .result:
            guard resultRows.indices.contains(indexPath.row) else { break }
            switch resultRows[indexPath.row] {
            case .open: openSubmittedJob()
            case .addToLibrary: addResultToLibrary()
            case .export: chooseExport(from: tableView.rectForRow(at: indexPath))
            case .completed, .delivery, .error: break
            }
        case .action:
            switch actionRow(at: indexPath.row) {
            case .submit: submit()
            case .addToQueue: addToQueue()
            case .cancel: viewModel.cancel()
            }
        case .runChapters:
            playRunChapter(at: indexPath.row)
        case .queue:
            break
        case .engine where indexPath.row == 0:
            let alert = UIAlertController(title: L10n.string("settings.audioEngineChoice"), message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: L10n.string("convert.usePreferences"), style: .default) { [weak self] _ in
                self?.viewModel.usesPreferences = true
                self?.reloadData()
            })
            for engine in TtsSelection.selectableEngines {
                alert.addAction(UIAlertAction(title: TtsSelection.displayName(forEngine: engine) ?? engine,
                                              style: .default) { [weak self] _ in
                    self?.viewModel.usesPreferences = false
                    self?.viewModel.engine = engine
                    self?.viewModel.allowSecondary = false
                    self?.reloadData()
                })
            }
            alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
            alert.popoverPresentationController?.sourceView = tableView
            alert.popoverPresentationController?.sourceRect = tableView.rectForRow(at: indexPath)
            present(alert, animated: true)
        case .flags where indexPath.row == Self.silenceTrimFlagRow:
            present(SilenceTrimControl.picker(from: tableView, at: indexPath) { [weak self] level in
                self?.viewModel.silenceTrimOverride = level
                self?.reloadData()
            }, animated: true)
        case .engine, .chapters, .flags:
            break
        }
    }

    override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard Section(rawValue: indexPath.section) == .queue, queue.rows.indices.contains(indexPath.row) else { return nil }
        let entry = queue.rows[indexPath.row]
        var actions: [UIContextualAction] = []
        let pauseActionTitle = queuePlaybackActionTitle(for: entry)
        if let title = pauseActionTitle {
            let action = UIContextualAction(style: .normal, title: title) { [weak self] _, _, done in
                done(self?.toggleQueuePause(id: entry.id) ?? false)
            }
            actions.append(action)
        }
        if entry.state != .running {
            actions.append(UIContextualAction(style: .destructive, title: L10n.string("convert.queue.remove")) {
                [weak self] _, _, done in
                guard let self, self.queue.entry(entry.id)?.state != .running else { done(false); return }
                self.queue.remove(entry.id)
                self.reloadData()
                done(true)
            })
        }
        let configuration = UISwipeActionsConfiguration(actions: actions)
        configuration.performsFirstActionWithFullSwipe = pauseActionTitle == nil
        return configuration
    }

    func presentPicker() {
        // An app-owned copy: PDF OCR text is saved beside the book, which a file opened
        // in place does not allow.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.acceptedTypes, asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    var selectedFileForTesting: URL? { viewModel.selectedFile }
    var isConvertingForTesting: Bool { viewModel.isSubmitting || queueEntryID != nil }

    /// The library hands a book over: the form shows it ready to convert. Nothing starts.
    func loadBook(file: URL, bookID: String) {
        loadViewIfNeeded()
        viewModel.recoverySelection = nil
        viewModel.recoveryLanguage = nil
        viewModel.selectedFile = file
        viewModel.chapters = ""
        currentBookID = bookID
        reloadData()
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
    }

    func openSubmittedJob() {
        guard let result = viewModel.session.result else { return }
        let snapshot: JobSnapshot
        do { snapshot = try result.snapshot() }
        catch {
            let alert = UIAlertController(title: L10n.string("convert.title"),
                message: AppErrorReporter.message(error, context: "Manual conversion result"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default))
            present(alert, animated: true)
            return
        }
        let detail = JobDetailScreenController(
            localSnapshot: snapshot,
            player: player,
            playbackClock: playbackClock
        )
        detail.title = L10n.string("convert.resultTitle")
        navigationController?.pushViewController(detail, animated: true)
    }

    func reloadData() {
        tableView.reloadData()
    }
}
extension ConversionQueuePresentation {
    static func tint(for state: ConversionQueueStore.State) -> UIColor {
        switch state {
        case .queued, .paused, .cancelled: return .secondaryLabel
        case .running: return .tintColor
        case .completed: return .systemGreen
        case .failed: return .systemRed
        }
    }
}

extension UIFont {
    func bold(_ isBold: Bool) -> UIFont {
        guard isBold, let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}
#endif
