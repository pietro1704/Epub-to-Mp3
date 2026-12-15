#if os(macOS)
import AppKit
import Combine

@MainActor
final class MacPlayerBarViewController: NSViewController {
    var onDismiss: () -> Void = {}
    private let player: AudioPlayer
    private let library: LibraryStore
    private let onStartPlayback: () -> Void
    private let onShowFullPlayer: () -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private let chapterLabel = NSTextField(labelWithString: "")
    private let etaLabel = NSTextField(labelWithString: "")
    private let coverView = NSImageView()
    private let playButton = NSButton()
    private let playSpinner = NSProgressIndicator()
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let rateButton = NSButton()
    private var cancellable: AnyCancellable?
    private var contentEdgeConstraints: [NSLayoutConstraint] = []
    static let coverSizePriority = NSLayoutConstraint.Priority(999)
    private var isCollapsed = true
    private(set) var refreshCount = 0
    private var shownCover: Data?

    init(player: AudioPlayer, library: LibraryStore, onStartPlayback: @escaping () -> Void, onShowFullPlayer: @escaping () -> Void) {
        self.player = player
        self.library = library
        self.onStartPlayback = onStartPlayback
        self.onShowFullPlayer = onShowFullPlayer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let background = NSVisualEffectView()
        background.material = .headerView
        background.blendingMode = .withinWindow
        coverView.imageScaling = .scaleProportionallyUpOrDown
        coverView.wantsLayer = true
        coverView.layer?.cornerRadius = 5
        coverView.layer?.masksToBounds = true
        coverView.image = NSImage(systemSymbolName: "book.closed", accessibilityDescription: nil)
        chapterLabel.textColor = .readableSecondaryLabel
        chapterLabel.font = .systemFont(ofSize: 11)
        etaLabel.textColor = .readableSecondaryLabel
        etaLabel.font = .systemFont(ofSize: 10)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        playButton.imagePosition = .imageOnly
        playButton.bezelStyle = .texturedRounded
        playButton.target = self
        playButton.action = #selector(togglePlayback)
        playSpinner.style = .spinning
        playSpinner.isDisplayedWhenStopped = false
        playSpinner.controlSize = .small
        playButton.setAccessibilityLabel(L10n.string("player.play"))
        playButton.toolTip = L10n.string("player.play")
        previousButton.image = NSImage(systemSymbolName: "backward.end.fill", accessibilityDescription: L10n.string("player.previousChapter"))
        previousButton.bezelStyle = .texturedRounded
        previousButton.target = self
        previousButton.action = #selector(previousChapter)
        previousButton.setAccessibilityLabel(L10n.string("player.previousChapter"))
        previousButton.toolTip = L10n.string("player.previousChapter")
        nextButton.image = NSImage(systemSymbolName: "forward.end.fill", accessibilityDescription: L10n.string("player.nextChapter"))
        nextButton.bezelStyle = .texturedRounded
        nextButton.target = self
        nextButton.action = #selector(nextChapter)
        nextButton.setAccessibilityLabel(L10n.string("player.nextChapter"))
        nextButton.toolTip = L10n.string("player.nextChapter")
        rateButton.bezelStyle = .texturedRounded
        rateButton.target = self
        rateButton.action = #selector(showRateMenu)
        rateButton.setAccessibilityLabel(L10n.string("player.speed"))
        rateButton.toolTip = L10n.string("player.speed")
        let labels = NSStackView(views: [titleLabel, chapterLabel, etaLabel])
        labels.orientation = .vertical
        labels.spacing = 2
        let info = NSStackView(views: [coverView, labels])
        info.orientation = .horizontal
        info.spacing = 10
        let openButton = NSButton()
        openButton.title = ""
        openButton.isBordered = false
        openButton.target = self
        openButton.action = #selector(showFullPlayer)
        openButton.setAccessibilityLabel(L10n.string("player.openFullPlayer"))
        openButton.toolTip = L10n.string("player.openFullPlayer")
        openButton.addSubview(info)
        info.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            info.leadingAnchor.constraint(equalTo: openButton.leadingAnchor),
            info.trailingAnchor.constraint(equalTo: openButton.trailingAnchor),
            info.topAnchor.constraint(equalTo: openButton.topAnchor),
            info.bottomAnchor.constraint(equalTo: openButton.bottomAnchor),
        ])
        let playControls = NSStackView(views: [playButton, playSpinner])
        playControls.orientation = .horizontal
        playControls.alignment = .centerY
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!,
                             target: self, action: #selector(dismissPlayer))
        close.setAccessibilityLabel(L10n.string("player.dismissMiniPlayer"))
        close.setAccessibilityIdentifier("miniPlayer.dismiss")
        let stack = NSStackView(views: [openButton, previousButton, playControls, nextButton, rateButton, close])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        background.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentEdgeConstraints = [
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ]
        // The bar is 0pt tall while nothing is playing; the content's own minimum height must yield to that
        // height instead of making AppKit log "Unable to simultaneously satisfy constraints".
        for edge in contentEdgeConstraints.suffix(2) { edge.priority = Self.coverSizePriority }
        NSLayoutConstraint.activate([
            info.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
        ])
        // The cover size is a preference, not a requirement: the bar collapses to height 0 while nothing is playing
        // and a required 44pt cover would make AppKit log "Unable to simultaneously satisfy constraints".
        for constraint in [coverView.widthAnchor.constraint(equalToConstant: 44),
                           coverView.heightAnchor.constraint(equalToConstant: 44)] {
            constraint.priority = Self.coverSizePriority
            constraint.isActive = true
        }
        if !isCollapsed {
            NSLayoutConstraint.activate(contentEdgeConstraints)
        }
        openButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        openButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in [previousButton, playButton, nextButton, rateButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        view = background
        view.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(dragPlayer(_:))))
        // The playback clock publishes four times a second; redraw only when something shown changes.
        cancellable = player.transportUpdates
            .compactMap { [weak self] state in self?.shown(state) }
            .removeDuplicates()
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        view.isHidden = collapsed
        if collapsed {
            NSLayoutConstraint.deactivate(contentEdgeConstraints)
        } else {
            NSLayoutConstraint.activate(contentEdgeConstraints)
        }
    }

    @objc private func dismissPlayer() { onDismiss() }

    @objc private func dragPlayer(_ gesture: NSPanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let direction: Double = view.isFlipped ? 1 : -1
        if MiniPlayerDismissal.shouldDismiss(distance: gesture.translation(in: view).y * direction,
            velocity: gesture.velocity(in: view).y * direction, height: view.bounds.height, cancelled: false) {
            onDismiss()
        }
    }

    @objc private func togglePlayback() {
        if player.isPlaying {
            player.pause()
            refresh()
            return
        }

        onStartPlayback()
        refresh()
    }
    @objc private func previousChapter() { player.previousChapter(); refresh() }
    @objc private func nextChapter() { player.nextChapter(); refresh() }
    @objc private func showRateMenu() {
        let menu = NSMenu()
        PlaybackRate.menuRates(selected: player.rate).forEach { rate in
            let item = NSMenuItem(title: rate.shortLabel, action: #selector(selectRate(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rate.rawValue
            item.state = rate == player.rate ? .on : .off
            menu.addItem(item)
        }
        rateButton.menu = menu
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: rateButton.bounds.maxY), in: rateButton)
    }
    @objc private func selectRate(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? Float, let rate = PlaybackRate(rawValue: raw) { player.setRate(rate) }
        refresh()
    }
    @objc private func showFullPlayer() { onShowFullPlayer() }

    private struct Shown: Equatable {
        let content: PlaybackTransportState.Content
        let remaining: String
        let bookID: String?
        let bookTitle: String?
        let cover: Data?
    }

    private func shown(_ transport: PlaybackTransportState) -> Shown {
        let book = currentBook()
        return Shown(content: transport.content, remaining: remainingText(transport),
                     bookID: book.id, bookTitle: book.entry?.resolvedTitle, cover: book.entry?.displayCoverPNG)
    }

    private func currentBook() -> (id: String?, entry: BookEntity?) {
        let id = player.location.playingBookID ?? player.location.readingBookID
        return (id, id.flatMap { id in library.books.first(where: { $0.id == id }) })
    }

    private func remainingText(_ transport: PlaybackTransportState) -> String {
        transport.clock.durationSeconds > 0
            ? L10n.string("player.remaining", formatTime(transport.playbackDurationSeconds - transport.playbackPositionSeconds))
            : ""
    }

    private func refresh() {
        refreshCount += 1
        let transport = player.transportState
        let state = transport.content
        let (currentBookID, book) = currentBook()
        let bookTitle = book?.resolvedTitle ?? state.job?.bookTitle ?? L10n.string("player.nothingPlaying")
        titleLabel.stringValue = state.job == nil ? bookTitle : state.chapterTitle
        chapterLabel.stringValue = state.job == nil ? "" : bookTitle
        etaLabel.stringValue = remainingText(transport)
        showCover(book?.displayCoverPNG)
        playButton.image = NSImage(systemSymbolName: state.isPlaying ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        playButton.setAccessibilityLabel(L10n.string(state.isPlaying ? "player.pause" : "player.play"))
        playButton.toolTip = L10n.string(state.isPlaying ? "player.pause" : "player.play")
        playButton.isHidden = state.isLoading
        if state.isLoading { playSpinner.startAnimation(nil) } else { playSpinner.stopAnimation(nil) }
        rateButton.title = state.rate.shortLabel
        playButton.isEnabled = state.job != nil || currentBookID != nil
        previousButton.isEnabled = state.job != nil
        nextButton.isEnabled = state.job != nil
        rateButton.isEnabled = state.job != nil
    }

    private func showCover(_ data: Data?) {
        guard data != shownCover else { return }
        shownCover = data
        coverView.image = data.flatMap(NSImage.init(data:)) ?? NSImage(systemSymbolName: "book.closed", accessibilityDescription: nil)
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

#endif
