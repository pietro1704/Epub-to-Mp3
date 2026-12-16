#if os(iOS)
import Combine
import UIKit

@MainActor
final class MainReaderScreenController: UIViewController {
    var library: LibraryStore
    var settings: AppSettings
    let player: AudioPlayer
    let playerPresentation: PlayerPresentation
    let bookmarkStore: BookmarkStore
    let location: ReaderLocation
    var sessionDefaults: UserDefaults { location.defaults }
    var pendingLaunchRestoreBookID: String?
    let conversionExecutor: RustConversionCoordinator.StreamingExecutor
    let readerControllerFactory: (@MainActor (BookEntity, Bool) -> BookOpenScreenController)?
    let openStageObserver: (@Sendable (String, UInt64) -> Void)?
    lazy var listeningSession = ReaderListeningSession(
        player: player, playerPresentation: playerPresentation, conversionExecutor: conversionExecutor,
        currentBookID: { [weak self] in self?.currentBook?.id }, library: { [weak self] in self?.library },
        reportFailure: { [weak self] in self?.reportListeningFailure($0) })
    let listeningRecovery = ReaderListeningRecovery()
    var languageResolutionTask: Task<Void, Never>?
    var onBrowseLibrary: (() -> Void)?
    var onReaderChromeVisibilityChanged: ((Bool) -> Void)?
    var onReaderLoadingChanged: ((Bool) -> Void)?

    let emptyPresentation = ReaderEmptyPresentation()
    let readerNavigation = ReaderNavigationPresentation()
    var cancellables: Set<AnyCancellable> = []
    var appearanceCancellable: AnyCancellable?
    var readerController: BookOpenScreenController?
    var readerBookID: String?
    var playbackLocationRequest: (bookID: String, target: ReaderGoToReadingTarget, jobID: String?)?
    var openingReaderBookID: String?
    var needsRenderAfterReaderOpen = false
    var readerTopToNavigation: NSLayoutConstraint!
    var readerTopToRoot: NSLayoutConstraint!
    /// Loading is a reader-content fact, not duplicated presentation state.
    var isLoadingBookContent: Bool { readerController?.isLoadingBookContent ?? false }

    func presentPlaybackContents(bookID: String, onSelect: @escaping (Int) -> Void,
                                 presentIn: @escaping (UIViewController) -> Void) -> Bool {
        guard readerBookID == bookID, let readerController, !readerController.isLoadingBookContent else { return false }
        readerController.contentsPresentation.presentTOC(onSelect: { [weak self] index in
            guard let self, self.readerBookID == bookID else { return }
            if self.player.snapshot?.playableChapters.contains(where: { $0.index == index && $0.downloadUrl != nil }) == true {
                onSelect(index)
            } else {
                self.startListening(presentsFullPlayer: false, requestedChapter: index)
            }
        }, presentIn: presentIn)
        return true
    }

    /// Positions the reader of the playing book under the full player. False only when there is nothing to
    /// show: the player is already down, or the book is not the one playing.
    func openAtPlayback(bookID: String) async -> Bool {
        guard library.books.contains(where: { $0.id == bookID }), location.playingBookID == bookID else {
            return false
        }
        let jobID = player.snapshot?.jobId
        let isSpeech = player.isUsingSpeechFallback
        var unknownReason: String?
        if isSpeech {
            if !player.isPlaybackForReaderBook(bookID) { unknownReason = "speech narrates no known page" }
        } else if let snapshot = player.snapshot {
            if !listeningSession.ownsPlaybackJob(snapshot.jobId, for: bookID) {
                let owner = await RetainedAudioOwner.resolve(snapshot)?.bookID
                // Audio proven to be another book's never moves this reader.
                if let owner, owner != bookID { return false }
                if owner == nil { unknownReason = "audio job owner unknown" }
            }
        } else {
            unknownReason = "no playback job"
        }
        guard !Task.isCancelled, playerPresentation.showingFullPlayer, location.playingBookID == bookID,
              library.books.contains(where: { $0.id == bookID }) else { return false }
        // The audio was replaced while its owner was being looked up: decide again about the new one.
        guard jobID == player.snapshot?.jobId, isSpeech == player.isUsingSpeechFallback else {
            return await openAtPlayback(bookID: bookID)
        }
        let target = unknownReason.map { ReaderGoToReadingTarget.saved(reason: $0) }
            ?? ReaderGoToReadingTarget(player: player, bookID: bookID)
        playbackLocationRequest = (bookID, target, player.snapshot?.jobId)
        location.setReadingBook(bookID)
        render()
        applyPlaybackLocationIfReady()
        return true
    }

    /// Runs before the player comes down when the reader is loaded, else under its loading cover.
    func applyPlaybackLocationIfReady() {
        guard let request = playbackLocationRequest else { return }
        guard currentBook?.id == request.bookID, request.jobID == player.snapshot?.jobId else {
            playbackLocationRequest = nil
            return
        }
        guard readerBookID == request.bookID, let readerController, !readerController.isLoadingBookContent else { return }
        playbackLocationRequest = nil
        var target = request.target
        // The narration went on while the book loaded.
        if case .narration = target, location.playingBookID == request.bookID,
           let current = ReaderPlaybackLocation(player: player) {
            target = .narration(current)
        }
        readerController.goToReading(target)
    }

    var currentBook: BookEntity? {
        guard let id = location.readingBookID,
              !id.isEmpty else { return nil }
        return library.books.first(where: { $0.id == id })
    }

    init(
        library: LibraryStore,
        settings: AppSettings,
        player: AudioPlayer,
        playerPresentation: PlayerPresentation,
        bookmarkStore: BookmarkStore,
        onBrowseLibrary: (() -> Void)?,
        conversionExecutor: @escaping RustConversionCoordinator.StreamingExecutor = RustConversionCoordinator.executeStreaming,
        sessionDefaults: UserDefaults? = nil,
        readerControllerFactory: (@MainActor (BookEntity, Bool) -> BookOpenScreenController)? = nil,
        openStageObserver: (@Sendable (String, UInt64) -> Void)? = nil
    ) {
        self.library = library
        self.settings = settings
        self.player = player
        self.playerPresentation = playerPresentation
        self.bookmarkStore = bookmarkStore
        self.onBrowseLibrary = onBrowseLibrary
        self.conversionExecutor = conversionExecutor
        let location = sessionDefaults.map { ReaderLocation(defaults: $0) } ?? player.location
        self.location = location
        self.pendingLaunchRestoreBookID = location.readingBookID
        self.readerControllerFactory = readerControllerFactory
        self.openStageObserver = openStageObserver
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        readerNavigation.install(in: view, target: self, closeAction: #selector(closeReaderTapped))
        emptyPresentation.install(in: view, target: self,
                                  browseAction: #selector(browseLibraryTapped), listenAction: #selector(listenTapped))
        applyReaderColors()
        bindAppearance()
        bind()
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        readerNavigation.updateHeight(in: view)
    }

    func update(
        library: LibraryStore,
        settings: AppSettings,
        onBrowseLibrary: (() -> Void)?
    ) {
        self.library = library
        let settingsChanged = self.settings !== settings
        self.settings = settings
        self.onBrowseLibrary = onBrowseLibrary
        if isViewLoaded {
            if settingsChanged { bindAppearance() }
            applyReaderColors()
        }
        render()
    }

    func bindAppearance() {
        appearanceCancellable = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard self?.settings.isEditingAppearance == false else { return }
                self?.applyReaderColors()
                self?.refreshBarReservation()
            }
    }

    /// The mini player appeared or went: let the reader recompute the room it leaves above the player.
    func refreshMiniPlayerReservation() { readerController?.view.setNeedsLayout() }

    /// Paginated layout reserves the top bar's space (see the 2026-11-23 ADR); scrolling layout overlays it.
    func refreshBarReservation() {
        guard let readerTopToNavigation, let readerTopToRoot else { return }
        let reserves = settings.readerLayout == .paginated
        guard readerTopToNavigation.isActive != reserves else { return }
        NSLayoutConstraint.deactivate([readerTopToNavigation, readerTopToRoot])
        (reserves ? readerTopToNavigation : readerTopToRoot).isActive = true
        view.setNeedsLayout()
    }

    func applyReaderColors() {
        let style: UIUserInterfaceStyle
        switch settings.readerPreferredColorScheme {
        case .dark: style = .dark
        case .light: style = .light
        case nil: style = .unspecified
        }
        if overrideUserInterfaceStyle != style { overrideUserInterfaceStyle = style }
        let colors = settings.readerColors
        view.backgroundColor = colors.background
        view.tintColor = colors.link
        readerNavigation.readerNavigationBar.tintColor = colors.link
        emptyPresentation.applyColors(foreground: colors.foreground)
        // Keep the native transparent navigation appearance and system material.
    }

    func bind() {
        listeningSession.observePlayback()
        player.restartReaderListening = { [weak self] chapter, ratio in
            guard let self, let book = self.currentBook,
                  self.location.readingBookID == book.id,
                  self.player.isPlaybackForReaderBook(book.id)
                    || self.player.snapshot?.jobId == book.lastJobId,
                  self.listeningSession.isListening(to: book.id)
                    || self.player.snapshot?.chapterProgress?.contains(where: { ($0.textOffset ?? 0) > 0 }) == true else { return false }
            self.startListening(presentsFullPlayer: false, requestedChapter: chapter, requestedRatio: ratio)
            return true
        }

        followNarrationSettings()

        library.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.autoClearMissingBookIfNeeded()
                self?.render()
            }
            .store(in: &cancellables)
    }

    var warmedModelMenuBookID: String?
    var narrationFollower: NarrationSettingsFollower?

    func render() {
        if let book = currentBook {
            showBook(book)
        } else {
            showEmptyState()
        }
        // Visible once a book is loaded (never for a never-converted book,
        // tapping it starts conversion in the background — mirrors the
        // macOS reader's "Play inicia a conversão/reprodução do livro").
        // Hidden while `BookOpenScreenController` is still parsing so the
        // open screen only ever shows cover+spinner, never chrome layered
        // on top of a blank/loading book.
        emptyPresentation.listenButton.isHidden = currentBook == nil || isLoadingBookContent
    }

    func showEmptyState() {
        removeReaderControllerIfNeeded()
        emptyPresentation.isHidden = false
        emptyPresentation.listenButton.isHidden = true
        readerNavigation.readerNavigationBar.isHidden = true
        readerNavigation.readerNavigationBackground.isHidden = true
    }

    func warmModelMenu(for book: BookEntity) {
        guard warmedModelMenuBookID != book.id else { return }
        warmedModelMenuBookID = book.id
        let bookID = book.id
        ReaderModelSwitch.warm(request: ReaderVoicePickerRequest(settings: settings, library: library, player: player,
            currentContext: { [weak self] in
                guard let self, let book = currentBook, book.id == bookID else { return nil }
                return listeningSession.voicePickerContext(for: book)
            }, restart: { _, _ in }))
    }

    func showBook(_ book: BookEntity) {
        warmModelMenu(for: book)
        emptyPresentation.isHidden = true
        readerNavigation.readerNavigationItem.title = book.resolvedTitle
        if readerController != nil, readerBookID == book.id {
            // The existing reader already owns this book. Re-loading it on
            // every library notification causes `loadBook()` to publish a
            // loading-state change, which re-enters `render()` indefinitely.
            return
        }
        guard openingReaderBookID == nil else {
            if openingReaderBookID != book.id { needsRenderAfterReaderOpen = true }
            return
        }
        openingReaderBookID = book.id
        let launchRestoreBookID = pendingLaunchRestoreBookID
        pendingLaunchRestoreBookID = nil
        let isLaunchRestore = launchRestoreBookID == book.id
        defer {
            openingReaderBookID = nil
            if needsRenderAfterReaderOpen {
                needsRenderAfterReaderOpen = false
                DispatchQueue.main.async { [weak self] in self?.render() }
            }
        }
        replaceActivePlaybackIfNeeded(for: book)
        warnMissingVoice(for: book)
        // Reset immersive chrome only when creating/opening a different
        // reader. Playback/title updates during pagination re-enter render()
        // but must not make the hidden mini player visible again.
        onReaderChromeVisibilityChanged?(false)
        readerNavigation.readerNavigationBar.isHidden = false
        readerNavigation.readerNavigationBar.alpha = 1
        readerNavigation.readerNavigationBackground.isHidden = false
        readerNavigation.readerNavigationBackground.alpha = 1

        removeReaderControllerIfNeeded()

        let shouldDeferInitialGesture = !isLaunchRestore
        let reader = readerControllerFactory?(book, shouldDeferInitialGesture) ?? BookOpenScreenController(
            book: book,
            library: library,
            settings: settings,
            bookmarkStore: bookmarkStore,
            player: player,
            openStageObserver: openStageObserver,
            sessionDefaults: sessionDefaults,
            deferInitialReaderGestures: shouldDeferInitialGesture
        )
        reader.onLoadStateChanged = { [weak self] isLoading in
            guard let self else { return }
            self.emptyPresentation.listenButton.isHidden = self.currentBook == nil || isLoading
            self.onReaderLoadingChanged?(isLoading)
            if !isLoading { self.applyPlaybackLocationIfReady() }
        }
        reader.onPlaybackChapterEstimates = { [weak self] estimates in
            self?.listeningSession.updateChapterEstimates(estimates, for: book.id)
        }
        reader.onListenRequested = { [weak self] in self?.startListeningFromMiniPlayer() }
        reader.onVoiceModelsRequested = { [weak self] in self?.presentVoiceModels(bookID: book.id) }
        reader.onPunctuationRequested = { [weak self] in self?.presentPunctuation(bookID: book.id) }
        reader.onPDFPlaybackRequested = { [weak self] anchor in
            guard let self, self.currentBook?.id == book.id else { return }
            self.startListening(presentsFullPlayer: false, requestedChapter: anchor.chapterIndex, pdfAnchor: anchor)
        }
        reader.onSelectionPlaybackRequested = { [weak self] chapter, ratio, anchor in
            guard let self, self.currentBook?.id == book.id else { return }
            self.startListening(presentsFullPlayer: false, requestedChapter: chapter, requestedRatio: ratio,
                                textAnchor: anchor)
        }
        reader.onChromeVisibilityRequested = { [weak self] isHidden in
            guard let self else { return }
            self.onReaderChromeVisibilityChanged?(isHidden)
        }
        addChild(reader)
        reader.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(reader.view)
        readerTopToNavigation = reader.view.topAnchor.constraint(
            equalTo: readerNavigation.readerNavigationBar.bottomAnchor,
            constant: ReaderNavigationPresentation.readerContentTopSpacing
        )
        readerTopToRoot = reader.view.topAnchor.constraint(equalTo: view.topAnchor)
        NSLayoutConstraint.activate([
            reader.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            reader.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            readerTopToRoot,
            reader.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        reader.didMove(toParent: self)
        refreshBarReservation()
        view.bringSubviewToFront(readerNavigation.readerNavigationBackground)
        view.bringSubviewToFront(readerNavigation.readerNavigationBar)
        readerController = reader
        readerBookID = book.id
        reader.installNavigationBarButtonItems(in: readerNavigation.readerNavigationItem)
        reader.clearTopBar(readerNavigation.readerNavigationBar)
        if playbackLocationRequest?.bookID != book.id {
            PlaybackBindingStore.setCurrentlyPlaying(
                bookID: book.id,
                chapterIndex: ReaderProgressStore.read(bookId: book.id)?.chapterIndex ?? 0,
                defaults: sessionDefaults
            )
        }

        // Do not mutate the library while rendering. `library.update` emits
        // `objectWillChange`, which calls `render()` again; updating
        // `lastOpenedAt` here creates an unbounded render/persist loop and
        // leaves the app at 100% CPU when a book is opened from the grid.
    }

    /// Opening a different book is a deliberate playback-context change.
    /// Keep the mini player, its queue, and the reader on one book instead
    /// of leaving an old AVQueuePlayer behind while the new reader updates
    /// the persisted book pointer.
    func replaceActivePlaybackIfNeeded(for book: BookEntity) {
        if let listeningBookID = listeningSession.listeningBookID, listeningBookID != book.id { listeningSession.cancel() }
        let activeBookID = location.playingBookID
        let hasActivePlayback = player.snapshot != nil || player.hasLoadedAudioQueue || player.isConverting
        guard Self.shouldReplaceActivePlayback(
            activeBookID: activeBookID,
            incomingBookID: book.id,
            hasActivePlayback: hasActivePlayback
        ) else {
            return
        }

        listeningSession.cancel()
        player.stop()
        player.clearConversionState()
    }

    static func shouldReplaceActivePlayback(
        activeBookID: String?,
        incomingBookID: String,
        hasActivePlayback: Bool
    ) -> Bool {
        hasActivePlayback && activeBookID != incomingBookID
    }

    /// Keeps reader chrome visually independent from the paginated surface.
    /// Chrome visibility changes only the overlay. The reading surface keeps
    /// the same physical-safe-area geometry and exact captured offset.
    @discardableResult
    func applyReaderPresentation(_ state: ReaderPresentationState, animated: Bool = false) -> Bool {
        let chromeChanged = readerController?.applyChromeVisibility(state.isChromeHidden) ?? false
        let reservesBar = settings.readerLayout == .paginated
        let navigationChanged = (readerTopToRoot?.isActive ?? false) == reservesBar
        readerNavigation.applyLayout(
            shouldShow: state.showsReaderNavigation,
            animated: animated,
            commitsLayout: false,
            readerTopToNavigation: readerTopToNavigation,
            readerTopToRoot: readerTopToRoot,
            reservesBar: reservesBar,
            in: view
        )
        return chromeChanged || navigationChanged
    }

    /// Called by the root constraint coordinator after its single animation
    /// reaches final geometry. TextKit must only repaginate at this point.
    func completeReaderChromeLayoutTransition() {
        readerController?.completeViewportTransition()
    }

    /// The root transition coordinator captures the viewport before any host
    /// constraint changes. Main remains an adapter, not a second owner.
    func captureReaderViewportTransition() {
        readerController?.prepareForViewportTransition()
    }

    func removeReaderControllerIfNeeded() {
        guard let readerController else { return }
        readerController.cancelBookOpen()
        readerController.installNavigationBarButtonItems(in: nil)
        readerController.willMove(toParent: nil)
        readerController.view.removeFromSuperview()
        readerController.removeFromParent()
        self.readerController = nil
        self.readerBookID = nil
        readerTopToNavigation = nil
        readerTopToRoot = nil
        readerNavigation.readerNavigationItem.rightBarButtonItems = nil
    }

    func autoClearMissingBookIfNeeded() {
        guard let id = location.readingBookID,
              !library.books.contains(where: { $0.id == id }) else { return }
        location.setReadingBook(nil)
    }

    @objc
    func closeReaderTapped() {
        location.setReadingBook(nil)
        onBrowseLibrary?()
    }

    @objc
    func browseLibraryTapped() {
        onBrowseLibrary?()
    }
}
#endif
