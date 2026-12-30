#if os(iOS)
import Combine
import UIKit
import UniformTypeIdentifiers

@MainActor
final class LibraryScreenController: UIViewController, UIDocumentPickerDelegate, UISearchResultsUpdating, UISearchBarDelegate {
    private let library: LibraryStore
    private let settings: AppSettings
    private let player: AudioPlayer
    private let playerPresentation: PlayerPresentation
    private let bookmarkStore: BookmarkStore

    private var sortMode = LibraryGridModel.SortMode.saved() {
        didSet { sortMode.save() }
    }
    private var selectedTag: String?
    private var searchQuery = ""
    private let columns = LibraryColumnPreference()
    private var downloadRequestID: UUID?
    private let gridController = LibraryGridController(metrics: .init())
    private var gridViewport: LibraryGridViewport?
    private var emptyStateScrollView: UIScrollView?
    private let emptyStateLabel = UILabel()
    private let addButton = UIButton(type: .system)
    private var cancellables = Set<AnyCancellable>()

    private static let acceptedTypes: [UTType] = SupportedImportTypes.all

    init(
        library: LibraryStore,
        settings: AppSettings,
        player: AudioPlayer,
        playerPresentation: PlayerPresentation,
        bookmarkStore: BookmarkStore
    ) {
        self.library = library
        self.settings = settings
        self.player = player
        self.playerPresentation = playerPresentation
        self.bookmarkStore = bookmarkStore
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("library.title")
        tabBarItem = UITabBarItem(
            title: L10n.string("nav.library"),
            image: UIImage(systemName: "books.vertical"),
            tag: 0
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance
        configureSearch()
        configureToolbar()
        configureGrid()
        configureEmptyState()
        reloadGrid(animated: false)
        observeRecentOrderChanges()
        // Otherwise a cover an earlier version could not read stays missing.
        Task { [library] in await library.refreshStoredCovers() }
    }

    /// The "recent" order comes from converter-core for the books as they are now, so the grid
    /// reloads whenever the books change (playback, opening, import) and when the app is
    /// foregrounded or active, not only when this screen appears.
    private func observeRecentOrderChanges() {
        // `$books` publishes before the value is stored; the main hop reads the new books.
        library.$books
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadGrid(animated: self?.view.window != nil) }
            .store(in: &cancellables)
        let center = NotificationCenter.default
        Publishers.Merge(
            center.publisher(for: UIApplication.willEnterForegroundNotification),
            center.publisher(for: UIApplication.didBecomeActiveNotification)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.reloadGrid(animated: false) }
        .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadGrid(animated: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        gridViewport?.updateForShell(self)
    }

    func refreshFromStores() {
        guard isViewLoaded else { return }
        reloadGrid(animated: false)
    }

    private func configureSearch() {
        let searchController = UISearchController(searchResultsController: nil)
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchResultsUpdater = self
        searchController.searchBar.placeholder = L10n.string("library.searchPlaceholder")
        searchController.searchBar.accessibilityIdentifier = "library.searchBar"
        searchController.searchBar.searchTextField.accessibilityIdentifier = "library.searchField"
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = true
        definesPresentationContext = true

        searchController.searchBar.delegate = self
    }

    private func configureToolbar() {
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(
                image: UIImage(systemName: "plus.circle.fill"),
                menu: makeAddMenu()
            ),
            UIBarButtonItem(
                image: UIImage(systemName: "ellipsis.circle"),
                menu: makeFilterMenu()
            ),
        ]
        navigationItem.rightBarButtonItems?[0].accessibilityLabel = L10n.string("library.addBook")
        navigationItem.rightBarButtonItems?[0].accessibilityHint = L10n.string("library.addBookHint")
        navigationItem.rightBarButtonItems?[1].accessibilityLabel = L10n.string("library.more")
        navigationItem.rightBarButtonItems?[1].accessibilityIdentifier = "library.more"
    }

    private func configureGrid() {
        gridController.setRequestedColumns(columns.requestedColumns)
        addChild(gridController)
        gridController.onOpen = { [weak self] book in
            guard let self else { return }
            // Matches the macOS flow: tapping a book opens the reader
            // directly, no intermediate Read/Listen/Download menu.
            // The root presents the active reader when its book identity changes.
            self.library.update(Self.touchLastOpened(book))
            self.player.location.setReadingBook(book.id)
        }
        gridController.onChooseLanguage = { [weak self] book in
            Task { [weak self] in
                guard let library = self?.library else { return }
                await BookLanguagePicker.edit(bookID: book.id,
                    analysis: { await ReaderModelSwitch.analysis(of: book, library: library) }, isCurrent: { [weak self] in
                    self?.library.books.contains(where: { $0.id == book.id }) == true
                })
            }
        }
        gridController.onToggleBackup = { [weak self] book in
            guard let self else { return }
            do {
                try self.library.setBackupExcluded(book.excludedFromBackup != true, of: book.id)
            } catch {
                NSLog("Backup exclusion failed: %@", error.localizedDescription)
            }
        }
        gridController.onChangeCover = { [weak self] book in
            guard let self else { return }
            let chooser = CoverChooserViewController(model: CoverChooserModel(bookID: book.id, library: self.library))
            self.present(UINavigationController(rootViewController: chooser), animated: true)
        }
        gridController.onRemove = { [weak self] book in
            self?.presentRemoveAlert(for: book)
        }
        gridController.onDownload = { [weak self] book in
            Task { await self?.downloadWholeBook(book) }
        }
        gridController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gridController.view)
        NSLayoutConstraint.activate([
            gridController.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            gridController.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            gridController.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
        ])
        gridViewport = LibraryGridViewport(grid: gridController.view, container: view)
        gridController.didMove(toParent: self)
    }

    /// Hands a library book to the Conversion tab (file and book id).
    var onConvertBook: ((URL, String) -> Void)?

    func downloadWholeBook(_ book: BookEntity) async {
        let requestID = UUID()
        downloadRequestID = requestID
        var action = BookDownloadAction(library: library, presentUnavailable: { [weak self] in
            await self?.showInConversion(bookID: book.id, requestID: requestID)
        })
        action.isCurrent = { [weak self] in self?.downloadRequestID == requestID }
        action.keep = { [weak self] book, snapshot, chapters in
            guard let self else { return }
            let downloads = ReaderChapterDownloads.shared(
                book: book, library: library, settings: settings, snapshot: snapshot)
            downloads.observe(owner: self, onChange: {}, onError: { [weak self] title, message in
                self?.presentMessage(title: title, message: message)
            })
            downloads.start(chapters)
        }
        action.resume = { [library, weak self] bookID in
            await CancelledConversionResume(
                run: { try await CancelledConversionResume.convert(bookID: $0, options: $1, library: library) },
                onError: { error in
                    self?.presentMessage(title: L10n.string("convert.title"),
                                         message: AppErrorReporter.message(error, context: "Library download"))
                }
            ).resume(bookID: bookID)
        }
        await action.download(bookID: book.id)
    }

    /// The Conversion tab shows the book ready to convert; nothing starts.
    private func showInConversion(bookID: String, requestID: UUID) async {
        do {
            let file = try await library.openBookFileAsync(id: bookID, markingRead: false)
            guard downloadRequestID == requestID else { return }
            onConvertBook?(file, bookID)
        } catch {
            guard downloadRequestID == requestID else { return }
            presentMessage(title: L10n.string("convert.title"),
                           message: AppErrorReporter.message(error, context: "Library download"))
        }
    }

    private func configureEmptyState() {
        emptyStateLabel.font = .preferredFont(forTextStyle: .body)
        emptyStateLabel.adjustsFontForContentSizeCategory = true
        emptyStateLabel.numberOfLines = 0
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.textColor = .secondaryLabel
        emptyStateLabel.text = [
            L10n.string("library.emptyTitle"),
            "",
            L10n.string("library.emptyDescription"),
        ].joined(separator: "\n")
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false

        var config = UIButton.Configuration.filled()
        config.title = L10n.string("library.addBook")
        config.image = UIImage(systemName: "plus")
        config.imagePadding = 8
        addButton.configuration = config
        addButton.menu = makeAddMenu()
        addButton.showsMenuAsPrimaryAction = true
        addButton.accessibilityLabel = L10n.string("library.addBook")
        addButton.accessibilityHint = L10n.string("library.addBookHint")
        addButton.translatesAutoresizingMaskIntoConstraints = false

        addButton.titleLabel?.numberOfLines = 0
        addButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let stack = UIStackView(arrangedSubviews: [emptyStateLabel, addButton])
        stack.axis = .vertical
        stack.spacing = 20
        emptyStateScrollView = IOSScrollableStack.install(stack, in: view)

    }

    private func reloadGrid(animated: Bool) {
        let model = libraryGridModel()
        gridController.apply(model: model, animated: animated)
        let isEmpty = model.arrangedBooks().isEmpty
        emptyStateScrollView?.isHidden = !isEmpty
        emptyStateLabel.isHidden = !isEmpty
        addButton.isHidden = !isEmpty
        gridController.view.isHidden = isEmpty
        navigationItem.rightBarButtonItems?[1].menu = makeFilterMenu()
    }

    private func libraryGridModel() -> LibraryGridModel {
        return LibraryGridModel(
            books: library.books,
            selectedTag: selectedTag,
            searchQuery: searchQuery,
            sortMode: sortMode
        )
    }

    private func makeFilterMenu() -> UIMenu {
        let columnActions = LibraryColumnPreference.choices.map { count in
            UIAction(title: L10n.string("library.columnCount", count),
                     state: columns.requestedColumns == count ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.columns.requestedColumns = count
                self.gridController.setRequestedColumns(count)
                self.navigationItem.rightBarButtonItems?[1].menu = self.makeFilterMenu()
            }
        }
        let search = UIAction(title: L10n.string("reader.search"), image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
            self?.navigationItem.searchController?.isActive = true
            self?.navigationItem.searchController?.searchBar.becomeFirstResponder()
        }
        let sortActions = LibraryGridModel.SortMode.allCases.map { mode in
            UIAction(
                title: mode.label,
                state: mode == sortMode ? .on : .off
            ) { [weak self] _ in
                self?.sortMode = mode
                self?.reloadGrid(animated: true)
            }
        }
        let tagActions: [UIAction] = [
            UIAction(
                title: L10n.string("library.allBooks"),
                state: selectedTag == nil ? .on : .off
            ) { [weak self] _ in
                self?.selectedTag = nil
                self?.reloadGrid(animated: true)
            }
        ] + library.allTags.map { tag in
            UIAction(
                title: tag,
                image: UIImage(systemName: "tag.fill"),
                state: selectedTag == tag ? .on : .off
            ) { [weak self] _ in
                self?.selectedTag = self?.selectedTag == tag ? nil : tag
                self?.reloadGrid(animated: true)
            }
        }
        return UIMenu(children: [
            search,
            UIMenu(title: L10n.string("library.columns"), children: columnActions),
            UIMenu(title: L10n.string("library.sortBy"), options: .displayInline, children: sortActions),
            UIMenu(title: L10n.string("library.tags"), options: .displayInline, children: tagActions),
        ])
    }

    private func makeAddMenu() -> UIMenu {
        UIMenu(children: [
            UIAction(title: L10n.string("discovery.chooseFiles"), image: UIImage(systemName: "folder")) {
                [weak self] _ in self?.chooseFiles()
            },
            UIAction(title: L10n.string("discovery.title"), image: UIImage(systemName: "books.vertical")) {
                [weak self] _ in self?.showPublicDomainDiscovery()
            },
        ])
    }

    private func showPublicDomainDiscovery() {
        let discovery = PublicDomainDiscovery { [library] in try await library.importBookAsync(from: $0) }
        let controller = PublicDomainViewController(discovery: discovery) { [weak self] book in
            self?.library.update(Self.touchLastOpened(book))
            ReaderSessionState.setCurrentlyReading(bookID: book.id)
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.isModalInPresentation = true
        present(navigation, animated: true)
    }

    private func chooseFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.acceptedTypes, asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { [weak self] in
            guard let self else { return }
            let outcomes = await self.importSelectedBooks(from: urls)
            if let error = outcomes.compactMap(\.error).first {
                self.present(Self.importErrorAlert(error), animated: true)
            }
        }
    }

    /// The picker and native tests share the actual asynchronous import boundary.
    func importSelectedBooks(from urls: [URL]) async -> [LibraryStore.ImportOutcome] {
        let outcomes = await library.importBooks(from: urls)
        if isViewLoaded { reloadGrid(animated: true) }
        return outcomes
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchQuery = searchController.searchBar.text ?? ""
        reloadGrid(animated: false)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchQuery = searchText
        reloadGrid(animated: false)
    }

    /// Where the book's sheet comes out of (iOS 26 anchors the sheet to its source).
    func removeSheetSource(for book: BookEntity) -> (view: UIView, rect: CGRect) {
        guard let anchor = gridController.anchor(forBookID: book.id) else {
            return (view, CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1))
        }
        return (anchor.view, anchor.rect)
    }

    private func presentRemoveAlert(for book: BookEntity) {
        let alert = UIAlertController(
            title: book.resolvedTitle,
            message: nil,
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: L10n.string("library.removeFromLibrary"), style: .destructive) { [weak self] _ in
            self?.remove(book: book)
        })
        alert.addAction(UIAlertAction(title: L10n.string("library.cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            let source = removeSheetSource(for: book)
            popover.sourceView = source.view
            popover.sourceRect = source.rect
        }
        present(alert, animated: true)
    }

    private func remove(book: BookEntity) {
        Task {
            do {
                try await LibraryBookRemoval(library: library, bookmarks: bookmarkStore)
                    .remove(bookID: book.id, legacyJobID: book.lastJobId)
                reloadGrid(animated: true)
            } catch {
                presentMessage(title: L10n.string("settings.storageRemovalFailedTitle"),
                               message: AppErrorReporter.message(error, context: #function))
            }
        }
    }

    /// Shared by the file picker and documents opened from other apps.
    static func importErrorAlert(_ error: String) -> UIAlertController {
        messageAlert(title: L10n.string("library.importError"),
                     message: AppErrorReporter.message(error, context: "Library import"))
    }

    static func importErrorAlert(_ error: Error) -> UIAlertController {
        messageAlert(title: L10n.string("library.importError"),
                     message: AppErrorReporter.message(error, context: "Library import"))
    }

    private static func messageAlert(title: String, message: String) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string("library.ok"), style: .default))
        return alert
    }

    private func presentMessage(title: String, message: String) {
        present(Self.messageAlert(title: title, message: message), animated: true)
    }

    private static func touchLastOpened(_ book: BookEntity) -> BookEntity {
        var updated = book
        updated.lastOpenedAt = Date()
        return updated
    }
}
#endif
