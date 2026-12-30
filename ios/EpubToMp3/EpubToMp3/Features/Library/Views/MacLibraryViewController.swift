#if os(macOS)
import AppKit
import Combine
import UniformTypeIdentifiers

/// AppKit library surface for macOS. This is intentionally independent of
/// legacy declarative library so the desktop grid does not pay diffing and
/// hosting costs of the mobile renderer.
@MainActor
final class MacLibraryViewController: NSViewController, NSSearchFieldDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let location: ReaderLocation
    private let library: LibraryStore
    private let bookmarkStore: BookmarkStore
    private let onOpenBook: (String) -> Void
    private let onDownloadBook: (String) -> Void
    private let onConvertBook: (String) -> Void
    /// Asks the listener before a book is removed, like the iOS action sheet.
    typealias RemovalConfirmation = @MainActor (_ title: String, _ window: NSWindow?) async -> Bool
    private let confirmRemoval: RemovalConfirmation
    private var cancellables: Set<AnyCancellable> = []
    private var sortMode = LibraryGridModel.SortMode.saved() {
        didSet { sortMode.save() }
    }
    private var selectedTag: String?
    private var searchQuery = ""
    private var books: [BookEntity] = []

    private let searchField = NSSearchField()
    private let toolbar = NSStackView()
    private let moreButton = NSButton()
    private let columns = LibraryColumnPreference()
    private let collectionView = MacLibraryCollectionView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let addButton = NSButton()
    private let toolbarAddButton = NSButton()

    private static let acceptedTypes: [UTType] = SupportedImportTypes.all

    init(
        library: LibraryStore, location: ReaderLocation = .standard,
        bookmarkStore: BookmarkStore,
        onOpenBook: @escaping (String) -> Void,
        onDownloadBook: @escaping (String) -> Void,
        onConvertBook: @escaping (String) -> Void,
        confirmRemoval: @escaping RemovalConfirmation = MacLibraryViewController.presentRemovalConfirmation
    ) {
        self.location = location
        self.library = library
        self.bookmarkStore = bookmarkStore
        self.onOpenBook = onOpenBook
        self.onDownloadBook = onDownloadBook
        self.onConvertBook = onConvertBook
        self.confirmRemoval = confirmRemoval
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("library.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureToolbar()
        configureCollectionView()
        configureEmptyState()
        bindStore()
        reload()
        view.setAccessibilityElement(false)
        // Covers stored before the upright PDF renderer would otherwise stay
        // mirrored until the book is opened again.
        Task { [library] in await library.refreshLegacyPdfCovers() }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // Reading progress changes while the reader covers the Library.
        reload()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        (collectionView.collectionViewLayout as? MacLibraryCollectionLayout)?.updateItemSize()
    }

    private func configureToolbar() {
        searchField.placeholderString = L10n.string("library.searchPlaceholder")
        searchField.delegate = self
        searchField.setAccessibilityLabel(L10n.string("library.searchPlaceholder"))
        searchField.setAccessibilityIdentifier("library.search")
        searchField.isHidden = true
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let search = NSButton(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!,
                              target: self, action: #selector(revealSearch))
        search.setAccessibilityLabel(L10n.string("reader.search"))
        search.setAccessibilityIdentifier("library.revealSearch")
        moreButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        moreButton.target = self
        moreButton.action = #selector(showMore)
        moreButton.setAccessibilityLabel(L10n.string("library.more"))
        moreButton.setAccessibilityIdentifier("library.more")
        let add = toolbarAddButton
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.target = self
        add.action = #selector(addTapped(_:))
        add.bezelStyle = .texturedRounded
        add.setAccessibilityLabel(L10n.string("library.addBook"))
        add.setAccessibilityIdentifier("library.add")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for item in [search, searchField, spacer, moreButton, add] { toolbar.addArrangedSubview(item) }
        toolbar.spacing = 8
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toolbar)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            toolbar.heightAnchor.constraint(greaterThanOrEqualToConstant: 32)
        ])
    }

    private func configureCollectionView() {
        let scrollView = MacLibraryScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.isSelectable = true
        collectionView.setAccessibilityElement(true)
        collectionView.setAccessibilityLabel(L10n.string("library.title"))
        collectionView.setAccessibilityIdentifier("library.collection")
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.delegate = self
        collectionView.itemMenu = { [weak self] indexPath in
            guard let self else { return nil }
            return self.collectionView(self.collectionView, menuForItemsAt: [indexPath])
        }
        collectionView.dataSource = self
        let layout = MacLibraryCollectionLayout()
        layout.requestedColumns = columns.chosenColumns
        collectionView.collectionViewLayout = layout
        scrollView.documentView = collectionView
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureEmptyState() {
        emptyLabel.stringValue = [
            L10n.string("library.emptyTitle"),
            "",
            L10n.string("library.emptyDescription"),
        ].joined(separator: "\n")
        emptyLabel.alignment = .center
        emptyLabel.textColor = .readableSecondaryLabel
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addButton.title = L10n.string("library.addBook")
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addButton.target = self
        addButton.action = #selector(addTapped(_:))
        addButton.isHidden = true
        addButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)
        view.addSubview(addButton)
        NSLayoutConstraint.activate([
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -30),
            addButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            addButton.topAnchor.constraint(equalTo: emptyLabel.bottomAnchor, constant: 18),
        ])
    }

    private func bindStore() {
        library.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: LocalAudioArtifactStore.didChangeNotification)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
    }

    private func reload() {
        let model = LibraryGridModel(
            books: library.books,
            selectedTag: selectedTag,
            searchQuery: searchQuery,
            sortMode: sortMode
        )
        books = model.arrangedBooks()
        collectionView.reloadData()
        let empty = books.isEmpty
        collectionView.isHidden = empty
        emptyLabel.isHidden = !empty || !library.books.isEmpty
        addButton.isHidden = !empty || !library.books.isEmpty
    }

    @objc private func showMore() {
        let menu = makeMoreMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.maxY), in: moreButton)
    }

    var arrangedBookIDs: [String] { books.map(\.id) }

    func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        let columnMenu = NSMenu()
        for count in LibraryColumnPreference.choices {
            let item = NSMenuItem(title: L10n.string("library.columnCount", count),
                                  action: #selector(changeColumns(_:)), keyEquivalent: "")
            item.target = self
            item.tag = count
            item.state = columns.chosenColumns == count ? .on : .off
            columnMenu.addItem(item)
        }
        let columnItem = NSMenuItem(title: L10n.string("library.columns"), action: nil, keyEquivalent: "")
        columnItem.submenu = columnMenu
        menu.addItem(columnItem)
        menu.addItem(.separator())
        for (index, mode) in LibraryGridModel.SortMode.allCases.enumerated() {
            let item = NSMenuItem(title: mode.label, action: #selector(changeSort(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = mode == sortMode ? .on : .off
            menu.addItem(item)
        }
        // Same tag filter as the iPhone menu: All Books, then one choice per tag.
        menu.addItem(.separator())
        let all = NSMenuItem(title: L10n.string("library.allBooks"), action: #selector(changeTag(_:)),
                             keyEquivalent: "")
        all.target = self
        all.state = selectedTag == nil ? .on : .off
        menu.addItem(all)
        for tag in library.allTags {
            let item = NSMenuItem(title: tag, action: #selector(changeTag(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tag
            item.state = selectedTag == tag ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func changeTag(_ sender: NSMenuItem) {
        let tag = sender.representedObject as? String
        selectedTag = tag == selectedTag ? nil : tag
        reload()
    }

    @objc private func changeSort(_ sender: NSMenuItem) {
        guard LibraryGridModel.SortMode.allCases.indices.contains(sender.tag) else { return }
        sortMode = LibraryGridModel.SortMode.allCases[sender.tag]
        reload()
    }

    @objc private func changeColumns(_ sender: NSMenuItem) {
        columns.requestedColumns = sender.tag
        guard let layout = collectionView.collectionViewLayout as? MacLibraryCollectionLayout else { return }
        layout.requestedColumns = columns.requestedColumns
        layout.updateItemSize()
    }

    @objc
    private func addTapped(_ sender: NSButton) {
        let menu = NSMenu()
        let files = NSMenuItem(title: L10n.string("discovery.chooseFiles"), action: #selector(chooseFiles), keyEquivalent: "")
        let discovery = NSMenuItem(title: L10n.string("discovery.title"), action: #selector(showPublicDomainDiscovery),
                                   keyEquivalent: "")
        for item in [files, discovery] {
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func showPublicDomainDiscovery() {
        let discovery = PublicDomainDiscovery { [library] in try await library.importBookAsync(from: $0) }
        let controller = MacPublicDomainViewController(discovery: discovery) { [weak self] book in
            self?.open(book)
        }
        presentAsSheet(controller)
    }

    @objc private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Self.acceptedTypes
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { [weak self] in
            guard let self else { return }
            let outcomes = await self.importSelectedBooks(from: urls)
            if let error = outcomes.compactMap(\.error).first {
                Self.presentImportError(NSError(domain: "LibraryStore", code: 6,
                    userInfo: [NSLocalizedDescriptionKey: error]))
            }
        }
    }

    /// The picker and native tests share the actual asynchronous import boundary.
    func importSelectedBooks(from urls: [URL]) async -> [LibraryStore.ImportOutcome] {
        let outcomes = await library.importBooks(from: urls)
        if isViewLoaded { reload() }
        return outcomes
    }

    func importBooks() {
        chooseFiles()
    }

    func focusSearch() {
        searchField.isHidden = false
        toolbar.layoutSubtreeIfNeeded()
        view.window?.makeFirstResponder(searchField)
    }

    @objc private func revealSearch() { focusSearch() }

    static func presentImportError(_ error: Error) {
        AppErrorReporter.message(error, context: "Library import")
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    func controlTextDidChange(_ notification: Notification) {
        searchQuery = searchField.stringValue
        reload()
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int { books.count }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let bookItem = MacBookCollectionItem(nibName: nil, bundle: nil)
        let book = books[indexPath.item]
        bookItem.configure(
            with: book,
            onOpen: { [weak self] in self?.open(book) },
            onConvert: { [weak self] in self?.onConvertBook(book.id) }
        )
        return bookItem
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let indexPath = indexPaths.first, books.indices.contains(indexPath.item) else { return }
        open(books[indexPath.item])
    }

    private func open(_ book: BookEntity) {
        location.setReadingBook(book.id)
        var updated = book
        updated.lastOpenedAt = Date()
        library.update(updated)
        onOpenBook(book.id)
    }

    func collectionView(_ collectionView: NSCollectionView,
                        menuForItemsAt indexPaths: Set<IndexPath>) -> NSMenu? {
        guard let indexPath = indexPaths.first, books.indices.contains(indexPath.item) else { return nil }
        let book = books[indexPath.item]
        let menu = NSMenu()
        let language = NSMenuItem(title: L10n.string("language.chooseTitle"),
            action: #selector(chooseBookLanguage(_:)), keyEquivalent: "")
        language.target = self
        language.representedObject = book.id
        menu.addItem(language)
        let cover = NSMenuItem(title: L10n.string("library.changeCover"),
                               action: #selector(changeBookCover(_:)), keyEquivalent: "")
        cover.target = self
        cover.representedObject = book.id
        menu.addItem(cover)
        let backup = NSMenuItem(title: L10n.string(BookBackupExclusion.menuTitleKey(isExcluded: book.excludedFromBackup == true)),
                                action: #selector(toggleBookBackup(_:)), keyEquivalent: "")
        backup.target = self
        backup.representedObject = book.id
        menu.addItem(backup)
        let remove = NSMenuItem(title: L10n.string("library.removeFromLibrary"),
                                action: #selector(removeSelectedBook(_:)),
                                keyEquivalent: "")
        remove.target = self
        remove.representedObject = book.id
        menu.addItem(remove)
        let download = NSMenuItem(title: L10n.string("library.downloadWholeBook"),
                                  action: #selector(downloadSelectedBook(_:)), keyEquivalent: "")
        download.target = self
        download.representedObject = book.id
        menu.insertItem(download, at: 0)
        if book.fileType.supportsAudioConversion {
            let convert = NSMenuItem(title: L10n.string("library.convertWholeBook"),
                                     action: #selector(convertSelectedBook(_:)), keyEquivalent: "")
            convert.target = self
            convert.representedObject = book.id
            menu.insertItem(convert, at: 0)
        }
        return menu
    }

    @objc private func chooseBookLanguage(_ sender: NSMenuItem) {
        guard let bookID = sender.representedObject as? String else { return }
        Task { [weak self] in
            guard let library = self?.library, let book = library.books.first(where: { $0.id == bookID }) else { return }
            await BookLanguagePicker.edit(bookID: bookID,
                analysis: { await ReaderModelSwitch.analysis(of: book, library: library) }, isCurrent: { [weak self] in
                self?.library.books.contains(where: { $0.id == bookID }) == true
            })
        }
    }

    @objc private func changeBookCover(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        presentAsSheet(MacCoverChooserViewController(model: CoverChooserModel(bookID: id, library: library)))
    }

    @objc private func toggleBookBackup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let book = library.books.first(where: { $0.id == id }) else { return }
        do {
            try library.setBackupExcluded(book.excludedFromBackup != true, of: id)
        } catch {
            let message = AppErrorReporter.message(error, context: "Book backup choice")
            guard let window = view.window else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = message
            alert.addButton(withTitle: L10n.string("library.ok"))
            alert.beginSheetModal(for: window, completionHandler: nil)
        }
    }

    @objc
    private func convertSelectedBook(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onConvertBook(id)
    }

    @objc
    private func downloadSelectedBook(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onDownloadBook(id)
    }

    /// Same choice as the iOS action sheet: the book's title, a destructive
    /// "Remove from library" and "Cancel". Without a window nothing is removed.
    static func presentRemovalConfirmation(title: String, window: NSWindow?) async -> Bool {
        guard let window else { return false }
        let alert = NSAlert()
        alert.messageText = title
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string("library.removeFromLibrary")).hasDestructiveAction = true
        alert.addButton(withTitle: L10n.string("library.cancel"))
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0 == .alertFirstButtonReturn) }
        }
    }

    @objc
    private func removeSelectedBook(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let book = library.books.first(where: { $0.id == id })
        let jobID = book?.lastJobId
        Task {
            guard await confirmRemoval(book?.resolvedTitle ?? id, view.window) else { return }
            do {
                try await LibraryBookRemoval(library: library, bookmarks: bookmarkStore)
                    .remove(bookID: id, legacyJobID: jobID)
            } catch {
                guard let window = view.window else { return }
                let alert = NSAlert()
                alert.messageText = L10n.string("settings.storageRemovalFailedTitle")
                alert.informativeText = AppErrorReporter.message(error, context: #function)
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }
}

/// Resolve the current cards on every query; collection items are recycled during layout.
private final class MacLibraryCollectionView: NSCollectionView {
    var itemMenu: ((IndexPath) -> NSMenu?)?

    /// AppKit asks the view for a contextual menu; NSCollectionViewDelegate has no per-item menu callback.
    /// The card's own buttons have no menu, so a right click on them reaches this view.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let indexPath = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else {
            return super.menu(for: event)
        }
        return itemMenu?(indexPath)
    }

    override func accessibilityChildren() -> [Any]? {
        visibleItems().map(\.view)
    }
}

/// Commit the document width and invalidate flow metrics before AppKit lays out items.
final class MacLibraryScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let collectionView = documentView as? NSCollectionView,
              let layout = collectionView.collectionViewLayout as? MacLibraryCollectionLayout else { return }
        layout.updateItemSize()
    }
}

private final class MacBookCollectionItem: NSCollectionViewItem {
    private let coverView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let authorField = NSTextField(labelWithString: "")
    private let factsField = NSTextField(wrappingLabelWithString: "")
    private var factsTask: Task<Void, Never>?
    private let openButton = NSButton()
    private let convertButton = NSButton()
    private var onOpen: (() -> Void)?

    override func loadView() {
        let root = NSView()
        coverView.imageScaling = .scaleProportionallyUpOrDown
        coverView.imageAlignment = .alignCenter
        coverView.translatesAutoresizingMaskIntoConstraints = false
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 2
        authorField.textColor = .readableSecondaryLabel
        authorField.lineBreakMode = .byTruncatingTail
        factsField.font = .preferredFont(forTextStyle: .caption1)
        factsField.textColor = .readableSecondaryLabel
        factsField.maximumNumberOfLines = 0
        factsField.lineBreakMode = .byWordWrapping
        factsField.isSelectable = false
        factsField.setAccessibilityIdentifier("library.book.facts")
        convertButton.title = L10n.string("library.convertWholeBook")
        convertButton.bezelStyle = .rounded
        convertButton.setAccessibilityIdentifier("library.book.convert")
        convertButton.translatesAutoresizingMaskIntoConstraints = false
        convertButton.target = self
        convertButton.action = #selector(convertBook)
        let stack = NSStackView(views: [coverView, titleField, authorField, factsField, convertButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        openButton.title = ""
        openButton.isBordered = false
        openButton.focusRingType = .none
        openButton.target = self
        openButton.action = #selector(openBook)
        openButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(openButton)
        NSLayoutConstraint.activate([
            coverView.widthAnchor.constraint(equalTo: root.widthAnchor),
            coverView.heightAnchor.constraint(equalTo: coverView.widthAnchor, multiplier: 1.5),
            titleField.widthAnchor.constraint(equalTo: root.widthAnchor),
            authorField.widthAnchor.constraint(equalTo: root.widthAnchor),
            factsField.widthAnchor.constraint(equalTo: root.widthAnchor),
            convertButton.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor),
            openButton.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            openButton.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            openButton.topAnchor.constraint(equalTo: root.topAnchor),
            openButton.bottomAnchor.constraint(equalTo: convertButton.topAnchor, constant: -5),
        ])
        view = root
    }

    private func showFacts(_ facts: LibraryBookFacts) {
        let lines = facts.lines()
        factsField.stringValue = lines.joined(separator: "\n")
        factsField.toolTip = factsField.stringValue
        openButton.setAccessibilityValue(lines.joined(separator: ", "))
    }

    func configure(with book: BookEntity, onOpen: @escaping () -> Void, onConvert: @escaping () -> Void) {
        self.onOpen = onOpen
        self.onConvert = onConvert
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityEnabled(true)
        view.setAccessibilityLabel(book.resolvedTitle)
        // A book this build cannot read offers no conversion control.
        convertButton.isHidden = !book.fileType.supportsAudioConversion
        view.setAccessibilityChildren(book.fileType.supportsAudioConversion ? [openButton, convertButton] : [openButton])
        view.setAccessibilityIdentifier("library.book.\(book.id)")
        openButton.setAccessibilityIdentifier("library.book.open.\(book.id)")
        openButton.setAccessibilityLabel(book.resolvedTitle)
        openButton.setAccessibilityHelp(L10n.string("library.openBook"))
        convertButton.setAccessibilityLabel(L10n.string("library.convertWholeBook"))
        convertButton.setAccessibilityIdentifier("library.book.convert.\(book.id)")
        titleField.stringValue = book.resolvedTitle
        authorField.stringValue = book.author ?? ""
        authorField.isHidden = book.author?.isEmpty ?? true
        showFacts(LibraryBookFacts(book: book))
        factsTask?.cancel()
        factsTask = Task { [weak self] in
            let facts = await Task.detached(priority: .utility) { await LibraryBookFactsReader().facts(for: book) }.value
            guard !Task.isCancelled else { return }
            self?.showFacts(facts)
        }
        coverView.image = book.displayCoverPNG.flatMap(NSImage.init(data:))
            ?? NSImage(systemSymbolName: book.fileType == .pdf ? "doc.richtext" : "book.closed",
                       accessibilityDescription: nil)
    }

    private var onConvert: (() -> Void)?

    @objc private func openBook() { onOpen?() }
    @objc private func convertBook() { onConvert?() }
}
#endif
