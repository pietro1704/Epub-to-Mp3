#if os(iOS)
import AVFoundation
import AVKit
import Combine
import MediaPlayer
import UIKit

@MainActor
final class FullPlayerScreenController: UIViewController {
    private let player: AudioPlayer
    private var library: LibraryStore
    private let playerPresentation: PlayerPresentation
    private let settings: AppSettings
    private let onStartListening: () -> Void
    var onPresentReaderContents: ((String, @escaping (Int) -> Void, @escaping (UIViewController) -> Void) -> Bool)?
    var onOpenReaderAtPlayback: ((String) -> Void)?
    private let content = FullPlayerContent()
    private lazy var overlayTransition = PlayerOverlayTransition(view: view, style: .sheet)
    private lazy var dismissInteraction = FullPlayerDismissInteraction(
        view: view,
        controls: { [weak self] in self?.nonDraggableViews ?? [] },
        onBegin: { [weak self] in self?.overlayTransition.beginInteraction() ?? false },
        onCancel: { [weak self] in self?.overlayTransition.restoreAfterInteraction() },
        onDismiss: { [weak self] in self?.playerPresentation.dismissFullPlayer() }
    )
    private var renderedRate: PlaybackRate?

    private var cancellables: Set<AnyCancellable> = []
    private var contentsAvailability: AnyCancellable?
    private var isScrubbing = false
    private var currentBookID: String? {
        player.location.playingBookID
    }

    init(
        player: AudioPlayer,
        library: LibraryStore,
        playerPresentation: PlayerPresentation,
        settings: AppSettings,
        onStartListening: @escaping () -> Void
    ) {
        self.player = player
        self.library = library
        self.playerPresentation = playerPresentation
        self.settings = settings
        self.onStartListening = onStartListening
        super.init(nibName: nil, bundle: nil)
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        content.install(in: view, actionTarget: self, actions: FullPlayerControlActions(
            closeTapped: #selector(closeTapped),
            scrubBegan: #selector(scrubBegan),
            scrubChanged: #selector(scrubChanged),
            scrubEnded: #selector(scrubEnded),
            previousChapterTapped: #selector(previousChapterTapped),
            skipBackTapped: #selector(skipBackTapped),
            playPauseTapped: #selector(playPauseTapped),
            skipForwardTapped: #selector(skipForwardTapped),
            nextChapterTapped: #selector(nextChapterTapped),
            tocTapped: #selector(tocTapped),
            coverTapped: #selector(coverTapped),
            goToReadingTapped: #selector(coverTapped)
        ), traits: traitCollection)
        bind()
        render()

        // Attached to the whole view (rather than only the drag-handle strip)
        // so the drag also works when starting on the blurred background or
        // the title/author/chapter labels, matching Apple Music/Podcasts.
        // `gestureRecognizer(_:shouldReceive:)` below excludes every
        // interactive control's frame so the scrubber, transport buttons,
        // volume slider, and AirPlay button keep receiving their own touches
        // untouched.
        dismissInteraction.install()
    }

    func refresh(library: LibraryStore) {
        self.library = library
        render(player.captureTransportSample())
    }

    func setPresented(_ visible: Bool, animated: Bool) {
        overlayTransition.setVisible(visible, animated: animated)
    }

    private func bind() {
        [library.objectWillChange, playerPresentation.objectWillChange]
            .forEach { publisher in
                publisher
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.render() }
                    .store(in: &cancellables)
            }

        player.readerPairing.$isPaired
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.renderGoToReading() }
            .store(in: &cancellables)

        player.transportContentUpdates
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)

        player.transportUpdates
            .sink { [weak self] state in self?.renderPlaybackPosition(state.sample) }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)

    }

    private func render(_ sample: PlaybackTransportState.Sample? = nil) {
        let transport = sample ?? player.transportState.sample
        let state = transport.content
        let currentBook = currentBookID.flatMap { id in
            library.books.first(where: { $0.id == id })
        }
        content.coverButton.isEnabled = currentBook != nil && (state.job != nil || (state.source == .speech))

        content.titleLabel.text = currentBook?.resolvedTitle ?? (state.job?.bookTitle ?? L10n.string("player.audiobookFallback"))
        content.titleLabel.superview?.setNeedsLayout()
        content.authorLabel.text = currentBook?.author
        content.authorLabel.isHidden = (content.authorLabel.text?.isEmpty ?? true)
        content.chapterLabel.text = state.job == nil
            ? L10n.string("player.chapter", (player.location.playingChapter ?? 0) + 1)
            : state.chapterTitle
        if let voice = state.job?.activeVoiceDisplayName {
            content.chapterLabel.text = (content.chapterLabel.text ?? "") + "\n" + voice
        }

        if let data = currentBook?.displayCoverPNG, let image = UIImage(data: data) {
            content.coverImageView.image = image
            content.coverImageView.contentMode = .scaleAspectFit
        } else {
            content.coverImageView.image = UIImage(systemName: "headphones")
            content.coverImageView.contentMode = .scaleAspectFit
        }

        content.layoutView.setNeedsLayout()
        renderPlaybackPosition(transport)
        renderSkipButtons()
        renderPlayPauseButton(state)
        renderRateMenu(state.rate)
        renderGoToReading()
        renderSleepMenu()
    }

    /// Offered whenever the reader is not showing the narrated passage and there is a book to open there.
    private func renderGoToReading() {
        content.goToReadingButton.isHidden = player.readerPairing.isPaired || !content.coverButton.isEnabled
    }

    private func renderSkipButtons() {
        let backward = PlayerTransportPresentation.configuredSkipInterval(forKey: AppSettings.playbackBackwardSecondsKey)
        let forward = PlayerTransportPresentation.configuredSkipInterval(forKey: AppSettings.playbackForwardSecondsKey)
        content.skipBackButton.setImage(UIImage(systemName: "gobackward.\(backward)"), for: .normal)
        content.skipForwardButton.setImage(UIImage(systemName: "goforward.\(forward)"), for: .normal)
        content.skipBackButton.accessibilityLabel = L10n.string("player.skipBack.seconds", backward)
        content.skipForwardButton.accessibilityLabel = L10n.string("player.skipForward.seconds", forward)
    }

    private func renderPlaybackPosition(_ transport: PlaybackTransportState.Sample) {
        let state = transport.content
        let snapshot = transport.clock
        content.slider.maximumValue = Float(max(snapshot.durationSeconds, 1))
        content.slider.isEnabled = snapshot.durationSeconds > 0
        let position = snapshot.positionSeconds
        if !isScrubbing && !state.isSeeking {
            content.slider.value = Float(position)
        }
        content.elapsedLabel.text = (state.isPositionApproximate ? "≈ " : "")
            + PlayerTransportPresentation.formatTime(transport.playbackPositionSeconds)
        let effectiveDuration = transport.effectiveDurationSeconds
        let effectiveEstimated = transport.isEffectiveDurationEstimated
        let rateAdjusted = ChapterPlaybackTimeline(
            estimate: effectiveEstimated ? effectiveDuration : nil,
            confirmed: effectiveEstimated ? nil : effectiveDuration)
            .remaining(position: position, rate: Double(state.rate.rawValue))
        content.remainingLabel.text = PlaybackClockLabels.remaining(
            duration: effectiveDuration, position: position,
            rate: Double(state.rate.rawValue), isEstimated: effectiveEstimated)
        content.remainingLabel.accessibilityLabel = effectiveEstimated
            ? L10n.string("player.estimatedRemaining", PlayerTransportPresentation.formatTime(rateAdjusted))
            : nil
    }

    private func renderPlayPauseButton(_ state: PlaybackTransportState.Content) {
        if state.isLoading {
            content.playPauseButton.setImage(nil, for: .normal)
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            content.playPauseButton.configuration = nil
            content.playPauseButton.subviews.forEach { subview in
                if subview is UIActivityIndicatorView { subview.removeFromSuperview() }
            }
            spinner.translatesAutoresizingMaskIntoConstraints = false
            content.playPauseButton.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: content.playPauseButton.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: content.playPauseButton.centerYAnchor),
            ])
        } else {
            content.playPauseButton.subviews.forEach {
                if $0 is UIActivityIndicatorView { $0.removeFromSuperview() }
            }
            content.playPauseButton.setImage(
                UIImage(systemName: state.isPlaying ? "pause.fill" : "play.fill"),
                for: .normal
            )
            content.playPauseButton.imageView?.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        }
        content.playPauseButton.accessibilityLabel = state.isPlaying
            ? L10n.string("player.pause")
            : L10n.string("player.play")
    }

    private func renderRateMenu(_ selected: PlaybackRate) {
        guard renderedRate != selected || content.rateButton.menu == nil else { return }
        renderedRate = selected
        var config = content.rateButton.configuration ?? UIButton.Configuration.plain()
        config.title = selected.shortLabel
        content.rateButton.configuration = config
        content.rateButton.menu = UIMenu(options: .singleSelection, children: PlaybackRate.menuRates(selected: selected).map { rate in
            UIAction(title: rate.shortLabel, state: rate == selected ? .on : .off) { [weak self] _ in
                self?.player.setRate(rate)
                self?.render()
            }
        })
    }

    private func renderSleepMenu() {
        let minutes = [0, 5, 15, 30, 45, 60]
        content.sleepButton.menu = UIMenu(children: minutes.map { minute in
            if minute == 0 {
                return UIAction(title: L10n.string("player.sleepTimerOption.off")) { [weak self] _ in
                    self?.player.setSleepTimer(seconds: 0)
                    self?.render()
                }
            }
            return UIAction(title: L10n.string("player.sleepTimerOption.\(minute)")) { [weak self] _ in
                self?.player.startSleepTimer(minutes: minute)
                self?.render()
            }
        })
        content.sleepButton.accessibilityLabel = L10n.string("player.sleepTimer")
    }

    @objc
    private func closeTapped() {
        playerPresentation.dismissFullPlayer()
    }

    /// Interactive controls whose own gesture/touch handling must never be
    /// stolen by `dismissPanGesture` (see `gestureRecognizer(_:shouldReceive:)`
    /// below). Computed rather than cached so it always reflects current
    /// frames/visibility without needing invalidation on layout changes.
    private var nonDraggableViews: [UIView] {
        [
            content.slider, content.volumeView, content.airPlayContainer,
            content.previousChapterButton, content.skipBackButton, content.playPauseButton, content.skipForwardButton, content.nextChapterButton,
            content.rateButton, content.goToReadingButton, content.tocButton, content.sleepButton, content.coverButton,
        ]
    }

    @objc
    private func previousChapterTapped() {
        player.previousChapter()
        render()
    }

    @objc
    private func skipBackTapped() {
        player.skipBackward()
        render()
    }

    @objc
    private func playPauseTapped() {
        InAppPlaybackRequest.perform(
            state: player.inAppPlaybackRequestState,
            controlPlayback: { ReaderPlaybackTapHandler.handle(player: player, presenting: self) },
            startListening: onStartListening
        )
        render()
    }

    @objc
    private func skipForwardTapped() {
        player.skipForward()
        render()
    }

    @objc
    private func nextChapterTapped() {
        player.nextChapter()
        render()
    }

    @objc
    private func scrubBegan() {
        isScrubbing = true
    }

    @objc
    private func scrubChanged() {
        content.elapsedLabel.text = PlayerTransportPresentation.formatTime(AudioPlayer.rateAdjustedDuration(
            seconds: TimeInterval(content.slider.value), rate: player.rate))
    }

    @objc
    private func scrubEnded() {
        isScrubbing = false
        player.seek(to: TimeInterval(content.slider.value))
        render()
    }

    @objc
    private func coverTapped() {
        guard content.coverButton.isEnabled, let bookID = currentBookID else { return }
        onOpenReaderAtPlayback?(bookID)
    }

    @objc
    private func tocTapped() {
        Task { [weak self] in await self?.presentPlaybackContents() }
    }

    private func presentReaderContents(for bookID: String, select: @escaping (Int) -> Void) -> Bool {
        onPresentReaderContents?(bookID, select, { [weak self] in self?.present($0, animated: true) }) ?? false
    }

    private func presentPlaybackContents() async {
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        let snapshot = player.snapshot
        let jobID = snapshot?.jobId
        let select: (Int) -> Void = { [weak self] index in
            guard let self, let current = self.player.snapshot, current.jobId == jobID,
                  let playable = current.playableChapters.firstIndex(where: { $0.index == index }) else { return }
            self.player.play(snapshot: current, startingAt: playable)
        }
        let readerBookID = currentBookID ?? (snapshot == nil ? player.location.readingBookID : nil)
        if let readerBookID, presentReaderContents(for: readerBookID, select: select) { return }

        guard let snapshot else { return }
        let owner = await RetainedAudioOwner.resolve(snapshot)
        guard player.snapshot?.jobId == jobID, presentedViewController == nil,
              viewIfLoaded?.window != nil else { return }
        let playableChapters = snapshot.playableChapters
        let playingEpubIndex = playableChapters.indices.contains(player.currentChapterIndex)
            ? playableChapters[player.currentChapterIndex].index
            : -1
        if let owner, owner.indexBase == 0,
           currentBookID == nil || owner.bookID == currentBookID,
           let book = library.books.first(where: { $0.id == owner.bookID }) {
            if book.id != readerBookID, presentReaderContents(for: book.id, select: select) { return }
            let rows: [ReaderTocRow]
            if let fulltext = LocalFulltextCache.read(bookId: book.id) {
                rows = ReaderContentsPresentation.sourceRows(
                    ReaderTocFlattener.rows(toc: fulltext.toc, chapters: fulltext.chapters), fulltext: fulltext)
            } else {
                rows = Self.fallbackRows(for: snapshot)
            }
            let sheet = ReaderContentsPresentation.makeSheet(book: book, rows: rows, library: library,
                settings: settings, snapshot: snapshot, playingIndex: playingEpubIndex,
                readingIndex: nil, canSelectChapter: { [weak self] index in
                    guard let self, self.currentBookID == nil || self.currentBookID == book.id,
                          let current = self.player.snapshot, current.jobId == jobID else { return false }
                    return current.playableChapters.contains { $0.index == index }
                }, onSelect: select)
            contentsAvailability = player.$snapshot
                .map { current -> Set<Int> in
                    guard let current, current.jobId == jobID else { return [] }
                    return Set(current.playableChapters.map(\.index))
                }
                .removeDuplicates()
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak sheet] _ in
                    (sheet?.topViewController as? TocScreenController)?.tableView.reloadData()
                }
            present(sheet, animated: true)
            return
        }
        let controller = UINavigationController(
            rootViewController: TocScreenController(
                fulltext: nil,
                snapshot: snapshot,
                currentChapterIndex: playingEpubIndex,
                readingChapterIndex: nil,
                onJump: select,
                onDownload: { [weak self] chapterIndex in
                    guard let self else { return }
                    self.requestAudioDownload(snapshot: snapshot, chapterIndex: chapterIndex)
                },
                onRemoveDownload: { chapterIndex in
                    Task { await AudiobookDownloads.shared.removeDownload(snapshot: snapshot, chapterIndex: chapterIndex) }
                },
                onDownloadAll: { [weak self] in
                    guard let self else { return }
                    self.requestAudioDownload(snapshot: snapshot, chapterIndex: nil)
                },
                onCancelDownloads: { Task { await AudiobookDownloads.shared.cancel(jobId: snapshot.jobId) } },
                onClearDownloads: { Task { await AudiobookDownloads.shared.clearDownloads(snapshot: snapshot) } }
            )
        )
        if let sheet = controller.sheetPresentationController {
            if #available(iOS 16.0, *) {
                sheet.detents = [
                    UISheetPresentationController.Detent.medium(),
                    UISheetPresentationController.Detent.large()
                ]
            }
        }
        present(controller, animated: true)
    }

    static func fallbackRows(for snapshot: JobSnapshot) -> [ReaderTocRow] {
        var chaptersByIndex: [Int: JobSnapshot.Chapter] = [:]
        for chapter in snapshot.playableChapters where chapter.index >= 0 {
            chaptersByIndex[chapter.index] = chapter
        }
        for chapter in snapshot.chapterProgress ?? [] where chapter.index >= 0 {
            if chaptersByIndex[chapter.index] == nil {
                chaptersByIndex[chapter.index] = chapter
            }
        }
        let indices: [Int]
        if let declaredTotal = snapshot.sourceChaptersTotal ?? snapshot.chaptersTotal, declaredTotal > 0 {
            indices = Set(0..<declaredTotal).union(chaptersByIndex.keys).sorted()
        } else {
            indices = chaptersByIndex.keys.sorted()
        }
        return indices.map { index in
            let title = chaptersByIndex[index]?.displayTitle ?? L10n.string("player.chapter", index + 1)
            return ReaderTocRow(title: title, level: 0, chapterIndex: index)
        }
    }

    private func requestAudioDownload(snapshot: JobSnapshot, chapterIndex: Int?) {
        Task {
            if let chapterIndex {
                await AudiobookDownloads.shared.enqueueSelected(snapshot: snapshot, epubZeroBasedIndices: [chapterIndex], baseURL: nil)
            } else {
                await AudiobookDownloads.shared.enqueueAll(snapshot: snapshot, baseURL: nil)
            }
        }
    }


}

#endif
