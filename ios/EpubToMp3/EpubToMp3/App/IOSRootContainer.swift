#if os(iOS)
import Combine
import UIKit

@MainActor
final class IOSRootContainerController: UIViewController {
    private let settings: AppSettings
    private let library: LibraryStore
    private let player: AudioPlayer
    private let playerPresentation: PlayerPresentation
    private let bookmarkStore: BookmarkStore
    private let readerOpenStageProfiler: IOSReaderOpenStageProfiler?

    private let shellController: IOSAppShellController
    private let readerController: MainReaderScreenController
    private let miniPlayerController: MiniPlayerContainerController
    private var fullPlayerController: FullPlayerScreenController?
    private var openReaderAtPlaybackTask: Task<Void, Never>?

    private var cancellables: Set<AnyCancellable> = []
    private var playbackRateSync: PlaybackRateSync?
    private var presentedErrorMessage: String?
    private var miniBottomToRoot: NSLayoutConstraint!
    private var miniBottomToTabBar: NSLayoutConstraint!
    private var miniPlayerMaximumHeight: NSLayoutConstraint!
    private let readerPresentationCoordinator = ReaderRootPresentationCoordinator()
    private var isCommittingInitialReaderPresentation = false
    private var reservesShellMiniPlayer = false
    /// The reader keeps room for the mini player while its book has playback, even when the chrome fades it.
    private var reservesReaderMiniPlayer = false
    /// Top safe-area inset measured while the status bar was still visible.
    private var readerReservedTopInset: CGFloat = 0
    private lazy var miniPlayerPresentation = IOSMiniPlayerPresentation(view: miniPlayerController.view)

    override var prefersStatusBarHidden: Bool {
        Self.shouldHideStatusBar(readerPresentationCoordinator.state)
    }

    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    /// The status bar comes and goes with the reader chrome.
    static func shouldHideStatusBar(_ state: ReaderPresentationState) -> Bool {
        state.hidesBottomChrome
    }

    /// Hiding the status bar shrinks the safe area on iPhones without a sensor housing. The reader gets the
    /// difference back, so its top inset stays fixed and the page never moves.
    static func readerTopCompensation(reservedTop: CGFloat, safeTop: CGFloat) -> CGFloat {
        max(0, reservedTop - safeTop)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyReaderTopInset()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        // The reserved inset belongs to the previous orientation.
        readerReservedTopInset = 0
        applyReaderTopInset()
        super.viewWillTransition(to: size, with: coordinator)
    }

    private func applyReaderTopInset() {
        let top = readerPresentationCoordinator.state.isReaderActive
            ? Self.readerTopCompensation(reservedTop: readerReservedTopInset, safeTop: view.safeAreaInsets.top)
            : 0
        if readerController.additionalSafeAreaInsets.top != top {
            readerController.additionalSafeAreaInsets.top = top
        }
    }

    init(
        settings: AppSettings,
        library: LibraryStore,
        player: AudioPlayer,
        playerPresentation: PlayerPresentation,
        bookmarkStore: BookmarkStore
    ) {
        if ProcessInfo.processInfo.arguments.contains("-uiTestFixture") {
            player.location.setReadingBook(nil)
        }
        self.settings = settings
        self.library = library
        self.player = player
        self.playerPresentation = playerPresentation
        self.bookmarkStore = bookmarkStore
        // The Settings speed and the player's speed are one preference.
        self.playbackRateSync = PlaybackRateSync(settings: settings, player: player, library: library)
        let profiler = ProcessInfo.processInfo.arguments.contains("-app21TimingProfile")
            ? IOSReaderOpenStageProfiler() : nil
        self.readerOpenStageProfiler = profiler
        self.shellController = IOSAppShellController(
            settings: settings,
            library: library,
            player: player,
            playerPresentation: playerPresentation,
            bookmarkStore: bookmarkStore
        )
        self.readerController = MainReaderScreenController(
            library: library,
            settings: settings,
            player: player,
            playerPresentation: playerPresentation,
            bookmarkStore: bookmarkStore,
            onBrowseLibrary: {
                player.location.setReadingBook(nil)
            },
            openStageObserver: profiler?.observer()
        )
        self.miniPlayerController = MiniPlayerContainerController(
            player: player,
            playbackClock: player.playbackClock,
            library: library,
            onTap: {
                playerPresentation.showFullPlayer()
            }
        )
        super.init(nibName: nil, bundle: nil)
        readerController.update(
            library: library,
            settings: settings,
            onBrowseLibrary: { [weak self] in
                self?.dismissReaderToLibrary()
            }
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func restorePlayback() {
        let onRestored: @MainActor () -> Void = { [weak self] in self?.refreshOverlayState() }
        #if DEBUG
        if UITestPlaybackFixture.restoreIfRequested(
            library: library, player: player, settings: settings, owner: self, onRestored: onRestored
        ) { return }
        #endif
        PlaybackRelaunchRestoration.restore(
            settings: settings, library: library, player: player, owner: self, onRestored: onRestored)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        readerOpenStageProfiler?.recordStartupStage("root_view_did_load_started")
        view.backgroundColor = .systemBackground
        IOSReaderPlaybackPreparation.hydrateCachedChapterTitles(player: player, owner: self)
        readerOpenStageProfiler?.recordStartupStage("root_chapter_titles_hydrated")
        restorePlayback()
        readerOpenStageProfiler?.recordStartupStage("root_playback_controls_restored")
        let openingBookIDs = Set([
            player.location.readingBookID,
            player.location.playingBookID,
        ].compactMap { $0 })
        LocalFulltextCache.startPrewarmingRecentBooks(excludingBookIDs: openingBookIDs)
        readerOpenStageProfiler?.recordStartupStage("root_prewarm_scheduled")
        readerOpenStageProfiler?.recordStartupStage("root_shell_embed_started")
        embed(shellController)
        readerOpenStageProfiler?.recordStartupStage("root_shell_embedded")
        readerOpenStageProfiler?.recordStartupStage("root_reader_embed_started")
        embed(readerController)
        readerOpenStageProfiler?.recordStartupStage("root_reader_embedded")
        embed(miniPlayerController)
        readerOpenStageProfiler?.recordStartupStage("root_mini_player_embedded")

        shellController.view.translatesAutoresizingMaskIntoConstraints = false
        readerController.view.translatesAutoresizingMaskIntoConstraints = false
        miniPlayerController.view.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            shellController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            shellController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            shellController.view.topAnchor.constraint(equalTo: view.topAnchor),
            shellController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            readerController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            readerController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            readerController.view.topAnchor.constraint(equalTo: view.topAnchor),

        miniPlayerController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        miniPlayerController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),

        ])
        readerOpenStageProfiler?.recordStartupStage("root_constraints_activated")

        miniBottomToRoot = miniPlayerController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        miniBottomToTabBar = miniPlayerController.view.bottomAnchor.constraint(equalTo: shellController.tabBar.topAnchor, constant: -8)
        miniPlayerMaximumHeight = miniPlayerController.view.heightAnchor.constraint(
            lessThanOrEqualToConstant: MiniPlayerLayoutMetrics.maximumOverlayHeight
        )
        setMiniPlayerBottomAnchor(readerActive: true)
        miniPlayerMaximumHeight.isActive = true

        let readerBottomToMiniPlayer = readerController.view.bottomAnchor.constraint(equalTo: miniPlayerController.view.topAnchor)
        let readerBottomToRoot = readerController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        readerBottomToRoot.isActive = true
        readerPresentationCoordinator.configureChromeLayout(
            rootView: view,
            readerBottomToMiniPlayer: readerBottomToMiniPlayer,
            readerBottomToRoot: readerBottomToRoot
        )
        readerController.onReaderChromeVisibilityChanged = { [weak self] isHidden in
            self?.setImmersiveReaderMode(isHidden)
        }
        readerController.onReaderLoadingChanged = { [weak self] isLoading in
            self?.setReaderLoadingMode(isLoading)
        }
        // Embedding the reader can synchronously start its book load before
        // the root's callbacks exist. Synchronize after every constraint is
        // installed so the initial loading cover owns the whole reader area.
        _ = readerPresentationCoordinator.setLoading(readerController.isLoadingBookContent)
        readerOpenStageProfiler?.recordStartupStage("root_reader_callbacks_installed")

        miniPlayerController.view.backgroundColor = .clear
        shellController.configureMiniPlayerAccessory(
            player: player,
            playbackClock: player.playbackClock,
            library: library,
            onTap: { [weak self] in
                self?.showFullPlayer()
            },
            onPlayRequested: { [weak self] in
                self?.readerController.startListeningFromMiniPlayer()
            }, onDismiss: { [weak self] in self?.dismissMiniPlayer() }
        )

        bindState()
        readerOpenStageProfiler?.recordStartupStage("root_state_bound")
        updateTheme(settings.readerTheme)
        readerOpenStageProfiler?.recordStartupStage("root_theme_updated")
        isCommittingInitialReaderPresentation = true
        refreshOverlayState()
        isCommittingInitialReaderPresentation = false
        readerOpenStageProfiler?.recordStartupStage("root_view_did_load_completed")
    }

    /// Only shell scroll content reserves overlay space; reader geometry has its own owner.
    /// Where the mini player sits in `target` while the reader reserves room for it (paginated text ends above it).
    func readerMiniPlayerReservation(in target: UIView) -> CGRect? {
        guard reservesReaderMiniPlayer else { return nil }
        let height = max(miniPlayerController.view.bounds.height, 94)
        let root = view.convert(CGRect(x: 0, y: view.bounds.maxY - height, width: view.bounds.width, height: height), to: target)
        return root
    }

    func shellMiniPlayerFrame(in target: UIView) -> CGRect? {
        guard reservesShellMiniPlayer else { return nil }
        if shellController.usesSystemBottomAccessory {
            return shellController.systemMiniPlayerFrame(in: target)
        }
        return miniPlayerController.view.convert(miniPlayerController.view.bounds, to: target)
    }

    private func setImmersiveReaderMode(_ isHidden: Bool) {
        guard let token = readerPresentationCoordinator.beginChromeTransition(
            to: isHidden,
            captureViewport: { [weak self] in self?.readerController.captureReaderViewportTransition() }
        ) else { return }
        if isHidden { readerReservedTopInset = view.safeAreaInsets.top }
        setNeedsStatusBarAppearanceUpdate()
        applyReaderTopInset()
        refreshOverlayState(viewportTransition: token)
    }

    private func setReaderLoadingMode(_ isLoading: Bool) {
        guard readerPresentationCoordinator.setLoading(isLoading) else { return }
        setNeedsStatusBarAppearanceUpdate()
        refreshOverlayState()
    }

    private func refreshMiniPlayerContent() {
        readerOpenStageProfiler?.recordStartupStage("root_mini_refresh_started")
        syncPlayerCoverArt()
        readerOpenStageProfiler?.recordStartupStage("root_now_playing_cover_synced")
        miniPlayerController.update(
            player: player,
            playbackClock: player.playbackClock,
            library: library,
            onTap: { [weak self] in
                self?.showFullPlayer()
            },
            onPlayRequested: { [weak self] in
                self?.readerController.startListeningFromMiniPlayer()
            }, onDismiss: { [weak self] in self?.dismissMiniPlayer() }
        )
        readerOpenStageProfiler?.recordStartupStage("root_mini_player_updated")
        shellController.refreshMiniPlayerAccessory(
            player: player,
            playbackClock: player.playbackClock,
            library: library,
            onTap: { [weak self] in
                self?.showFullPlayer()
            },
            onPlayRequested: { [weak self] in
                self?.readerController.startListeningFromMiniPlayer()
            }, onDismiss: { [weak self] in self?.dismissMiniPlayer() }
        )
        readerOpenStageProfiler?.recordStartupStage("root_shell_mini_player_updated")
    }

    private func syncPlayerCoverArt() {
        guard IOSReaderCoverArtSyncPolicy.shouldPublishNowPlayingCover(
            hasSnapshot: player.snapshot != nil,
            isConverting: player.isConverting,
            hasLoadedAudioQueue: player.hasLoadedAudioQueue
        ) else { return }
        PlayerCoverArtPublisher.publish(player: player, library: library)
    }

    private func applyReaderChromeLayout(
        viewportTransition: ReaderViewportTransition.Token? = nil,
        needsFinalLayout: Bool = false
    ) {
        readerOpenStageProfiler?.recordStartupStage("root_chrome_layout_started")
        readerPresentationCoordinator.applyChromeLayout(
            transition: viewportTransition,
            needsFinalLayout: needsFinalLayout,
            deferInitialLayout: isCommittingInitialReaderPresentation,
            restoreViewport: { [weak self] in self?.readerController.completeReaderChromeLayoutTransition() }
        )
        readerOpenStageProfiler?.recordStartupStage("root_chrome_layout_completed")
    }

    private func showFullPlayer() {
        ensureFullPlayerController()
        playerPresentation.showFullPlayer()
        refreshOverlayState()
    }

    private func ensureFullPlayerController() {
        guard fullPlayerController == nil, isViewLoaded else { return }
        let controller = FullPlayerScreenController(
            player: player,
            library: library,
            playerPresentation: playerPresentation,
            settings: settings,
            onStartListening: { [weak self] in
                self?.readerController.startListeningFromMiniPlayer()
            }
        )
        controller.onPresentReaderContents = { [weak self] bookID, select, present in
            self?.readerController.presentPlaybackContents(bookID: bookID, onSelect: select, presentIn: present) ?? false
        }
        controller.onOpenReaderAtPlayback = { [weak self] bookID in
            guard let self else { return }
            self.openReaderAtPlaybackTask?.cancel()
            self.openReaderAtPlaybackTask = Task { [weak self] in
                guard let self, await self.readerController.openAtPlayback(bookID: bookID) else { return }
                self.playerPresentation.dismissFullPlayer()
                self.refreshOverlayState()
            }
        }
        fullPlayerController = controller
        embed(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        controller.view.backgroundColor = .clear
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        view.layoutIfNeeded()
        controller.setPresented(false, animated: false)
    }

    func updateTheme(_ theme: ReaderTheme) {
        let colors = settings.readerColors
        view.backgroundColor = colors.background
        miniPlayerController.applyReaderBackground(colors.background)
        shellController.applyTheme(theme, preferredColorScheme: settings.readerPreferredColorScheme)
        readerController.update(
            library: library,
            settings: settings,
            onBrowseLibrary: { [weak self] in self?.dismissReaderToLibrary() }
        )
        refreshMiniPlayerContent()
        fullPlayerController?.refresh(library: library)
        switch settings.readerPreferredColorScheme {
        case .dark:
            overrideUserInterfaceStyle = .dark
        case .light:
            overrideUserInterfaceStyle = .light
        case nil:
            overrideUserInterfaceStyle = .unspecified
        }
    }

    /// A full player may be restored before the reader controller is shown.
    /// Restore its TOC titles from the local parsed-book cache so every
    /// playback surface has canonical metadata immediately after launch.
    func refreshOverlayState(
        viewportTransition: ReaderViewportTransition.Token? = nil
    ) {
        readerOpenStageProfiler?.recordStartupStage("root_overlay_refresh_started")
        refreshMiniPlayerContent()
        readerOpenStageProfiler?.recordStartupStage("root_overlay_mini_content_updated")
        let currentBookID = player.location.playingBookID
        let currentlyReadingBookID = player.location.readingBookID
        let availableBookIDs = Set(library.books.map(\.id))
        let readerActive = currentlyReadingBookID.flatMap { id in availableBookIDs.contains(id) ? id : nil } != nil
        let activeBookID = currentlyReadingBookID ?? currentBookID
        let dismissal = MiniPlayerDismissal()
        let showMini = !dismissal.isDismissed(bookID: activeBookID) && IOSMiniPlayerPolicy.shouldShow(
            currentBookID: currentBookID,
            currentlyReadingBookID: currentlyReadingBookID,
            availableBookIDs: availableBookIDs
        )

        let wasImmersive = readerPresentationCoordinator.state.isChromeHidden
        let wasReaderActive = readerPresentationCoordinator.state.isReaderActive
        readerPresentationCoordinator.setReaderActive(readerActive)
        if wasReaderActive != readerActive {
            setNeedsStatusBarAppearanceUpdate()
            applyReaderTopInset()
        }
        readerController.view.isHidden = !readerActive
        // The reader owns the full screen while open. The library/settings/
        // conversion tabs must not remain visible underneath its player bar.
        if readerActive {
            shellController.setSystemMiniPlayerVisible(false, animated: false)
        }
        shellController.setReaderTabBarHidden(
            readerActive,
            animated: !isCommittingInitialReaderPresentation
        )
        setMiniPlayerBottomAnchor(readerActive: readerActive)
        if !readerActive {
            if wasImmersive {
                setNeedsStatusBarAppearanceUpdate()
            }
        }
        let needsFinalReaderLayout = readerController.applyReaderPresentation(readerPresentationCoordinator.state,
            animated: viewportTransition != nil && !isCommittingInitialReaderPresentation)
        readerOpenStageProfiler?.recordStartupStage("root_reader_presentation_applied")
        applyReaderChromeLayout(
            viewportTransition: viewportTransition,
            needsFinalLayout: needsFinalReaderLayout
        )
        let miniShouldBeVisible = readerActive
            ? readerPresentationCoordinator.state.showsMiniPlayer(bookHasPlayback: showMini)
            : showMini
        reservesShellMiniPlayer = !readerActive && miniShouldBeVisible
        let reservesReaderMini = readerActive && showMini && !readerPresentationCoordinator.state.isLoading
        if reservesReaderMini != reservesReaderMiniPlayer {
            reservesReaderMiniPlayer = reservesReaderMini
            readerController.refreshMiniPlayerReservation()
        }
        if shellController.supportsSystemBottomAccessory, !readerActive {
            shellController.setSystemMiniPlayerVisible(miniShouldBeVisible, animated: true)
            miniPlayerPresentation.hideImmediately()
        } else {
            shellController.setSystemMiniPlayerVisible(false, animated: false)
            miniPlayerPresentation.setVisible(
                visible: miniShouldBeVisible,
                animated: !isCommittingInitialReaderPresentation
            )
        }
        let visibleShellContent = (shellController.selectedViewController as? UINavigationController)?.visibleViewController
            ?? shellController.selectedViewController
        visibleShellContent?.viewIfLoaded?.setNeedsLayout()
        if playerPresentation.showingFullPlayer {
            ensureFullPlayerController()
        }
        fullPlayerController?.setPresented(playerPresentation.showingFullPlayer,
            animated: !isCommittingInitialReaderPresentation)
        readerOpenStageProfiler?.recordStartupStage("root_overlay_visibility_updated")
        presentPlayerErrorIfNeeded()
        readerOpenStageProfiler?.recordStartupStage("root_overlay_refresh_completed")
    }

    /// The overlay has exactly one vertical owner. Keeping both anchors active
    /// during a tab-bar transition collapses the mini player to the tab bar's
    /// height and forces UIKit to break its content constraints.
    private func setMiniPlayerBottomAnchor(readerActive: Bool) {
        NSLayoutConstraint.deactivate([miniBottomToRoot, miniBottomToTabBar])
        (readerActive ? miniBottomToRoot : miniBottomToTabBar).isActive = true
    }

    private func dismissMiniPlayer() {
        MiniPlayerDismissal().dismiss(readingBookID:
            player.location.readingBookID,
            playingBookID: player.location.playingBookID)
        readerController.dismissListeningSession()
        playerPresentation.dismissFullPlayer()
        refreshOverlayState()
    }

    private func dismissReaderToLibrary() {
        player.location.setReadingBook(nil)
        refreshOverlayState()
    }

    private func bindState() {
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateTheme(self.settings.readerTheme)
            }
            .store(in: &cancellables)
        playerPresentation.$showingFullPlayer
            .handleEvents(receiveOutput: { [weak self] isPresented in
                if !isPresented { self?.openReaderAtPlaybackTask?.cancel() }
            })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshOverlayState() }
            .store(in: &cancellables)
        library.objectWillChange
            .sink { [weak self] _ in self?.refreshOverlayState() }
            .store(in: &cancellables)
        // A picked cover reaches the player and Now Playing once it has landed.
        library.$books.map { $0.map(\.coverCacheKey) }.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshOverlayState() }
            .store(in: &cancellables)
        player.transportContentUpdates
            .sink { [weak self] _ in self?.refreshOverlayState() }
            .store(in: &cancellables)
        // `UserDefaults.didChangeNotification` is posted synchronously on
        // whatever thread called `UserDefaults.set` — including the
        // background `persistenceQueue` used by `LibraryStore.persist()`
        // (moved off main to avoid blocking the UI on JSON encode). Without
        // `.receive(on: .main)` here, `refreshOverlayState()` — MainActor
        // isolated via this controller — runs off the main executor and
        // Swift's runtime isolation check crashes with
        // `dispatch_assert_queue_fail` the moment a book is added/removed.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshOverlayState() }
            .store(in: &cancellables)
    }

    private func embed(_ child: UIViewController) {
        addChild(child)
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }

    private func presentPlayerErrorIfNeeded() {
        guard let error = player.lastError?.errorDescription, error != presentedErrorMessage else { return }
        presentedErrorMessage = error
        let alert = UIAlertController(
            title: L10n.string("player.error.title"),
            message: error,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default) { [weak self] _ in
            self?.player.lastError = nil
            self?.presentedErrorMessage = nil
        })
        if presentedViewController == nil {
            present(alert, animated: true)
        }
    }
}

#endif
