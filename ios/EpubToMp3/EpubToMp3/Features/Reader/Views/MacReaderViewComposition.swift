#if os(macOS)
import AppKit
import PDFKit
import Combine

private final class MacReaderResumeFollowingButton: NSButton {
    var onPress: (() -> Void)?
    @objc func pressed() { onPress?() }
}

@MainActor
final class MacReaderViewComposition {
    struct Actions {
        let close: Selector
        let contents: Selector
        let search: Selector
        let settings: Selector
        let footnotes: Selector
        let listen: Selector
        let voiceModels: Selector
        let punctuation: Selector
        let retryLoading: Selector

        init(close: Selector, contents: Selector, search: Selector, settings: Selector,
             footnotes: Selector = NSSelectorFromString("showFootnotes"),
             listen: Selector = NSSelectorFromString("listenFromReader"),
             voiceModels: Selector = NSSelectorFromString("showVoiceModels:"),
             punctuation: Selector = NSSelectorFromString("showPunctuation:"), retryLoading: Selector) {
            self.close = close
            self.contents = contents
            self.search = search
            self.settings = settings
            self.footnotes = footnotes
            self.listen = listen
            self.voiceModels = voiceModels
            self.punctuation = punctuation
            self.retryLoading = retryLoading
        }
    }
    let view: NSView
    private unowned let target: NSViewController
    let settings: AppSettings
    private let actions: Actions
    let loading: MacReaderLoadingPresentation
    private let onLink: (URL, String) -> Bool
    private let onKeyDown: (NSEvent) -> Bool
    private let onPageTap: (Bool) -> Void
    private let onBuildSelectionMenu: (NSRange) -> [NSMenuItem]
    let chaptersTable: NSTableView = {
        let table = NSTableView()
        table.setAccessibilityLabel(L10n.string("reader.contents"))
        return table
    }()
    let textView = MacReaderTextView()
    let contentScrollView: NSScrollView = MacReaderScrollView()
    /// The paginated reader's "x of y", on its own strip below the text.
    let pageIndicator = NSTextField(labelWithString: "")
    private var contentBottomToSafeArea: NSLayoutConstraint?
    private var contentBottomToPageIndicator: NSLayoutConstraint?
    let toolbar = NSStackView()
    /// Set when the window toolbar hosts close and the reader tools; the header then keeps only the title.
    var onWindowToolbarChange: (() -> Void)?
    private var closeButton: NSButton?
    var windowToolbarViews: [NSView] {
        guard onWindowToolbarChange != nil, !chromeIsHidden, let closeButton, let toolBar else { return [] }
        return [closeButton] + toolBar.shownViews
    }
    private let chromeBackground = NSVisualEffectView()
    let headerFill = NSView()
    let bookTitleLabel = NSTextField(labelWithString: "")
    let chapterTitleLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    let tocPopover = NSPopover()
    let settingsPopover = NSPopover()
    private(set) var toolBar: MacReaderToolBar?

    /// Closes the open reader popover. False when none is open.
    func dismissOpenPopover() -> Bool {
        guard let popover = [settingsPopover, tocPopover].first(where: \.isShown) else { return false }
        popover.performClose(nil)
        return true
    }

    init(view: NSView, target: NSViewController, settings: AppSettings, actions: Actions,
         cancelJourney: @escaping () -> Void, onLink: @escaping (URL, String) -> Bool,
         onKeyDown: @escaping (NSEvent) -> Bool, onPageTap: @escaping (Bool) -> Void,
         onBuildSelectionMenu: @escaping (NSRange) -> [NSMenuItem]) {
        self.view = view
        self.target = target
        self.settings = settings
        self.actions = actions
        loading = MacReaderLoadingPresentation(cancelJourney: cancelJourney)
        self.onLink = onLink
        self.onKeyDown = onKeyDown
        self.onPageTap = onPageTap
        self.onBuildSelectionMenu = onBuildSelectionMenu
    }

    func configure() {
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.string("reader.close")) ?? NSImage(), target: target, action: actions.close)
        close.bezelStyle = .texturedRounded
        close.toolTip = L10n.string("reader.close")
        close.setAccessibilityIdentifier("reader.close")

        let tools = MacReaderToolBar { [weak self] tool, sender in
            guard let self else { return }
            switch tool {
            case .appearance: self.target.perform(self.actions.settings, with: sender)
            case .contents: self.target.perform(self.actions.contents, with: sender)
            case .search: self.target.perform(self.actions.search)
            case .footnotes: self.target.perform(self.actions.footnotes)
            case .listen: self.target.perform(self.actions.listen)
            case .voiceModels: self.target.perform(self.actions.voiceModels, with: sender)
            case .punctuation: self.target.perform(self.actions.punctuation, with: sender)
            }
        }
        toolBar = tools
        closeButton = close

        bookTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        bookTitleLabel.alignment = .center
        bookTitleLabel.lineBreakMode = .byTruncatingTail
        bookTitleLabel.setAccessibilityIdentifier("reader.title")
        bookTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let inWindowToolbar = onWindowToolbarChange != nil
        let leadingControls = NSStackView(views: inWindowToolbar ? [] : [close])
        leadingControls.orientation = .horizontal
        leadingControls.spacing = 8
        let leadingSpacer = NSView()
        leadingSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let trailingSpacer = NSView()
        trailingSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toolbar.addArrangedSubview(leadingControls)
        toolbar.addArrangedSubview(leadingSpacer)
        toolbar.addArrangedSubview(bookTitleLabel)
        toolbar.addArrangedSubview(trailingSpacer)
        if inWindowToolbar {
            tools.onChange = { [weak self] in self?.onWindowToolbarChange?() }
        } else {
            for tool in tools.views { toolbar.addArrangedSubview(tool) }
        }
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        toolbar.spacing = 10
        toolbar.distribution = .fill
        // Equal spacers give the title a single position between the controls.
        let balance = leadingSpacer.widthAnchor.constraint(equalTo: trailingSpacer.widthAnchor)
        balance.priority = .defaultHigh
        balance.isActive = true
        toolbar.wantsLayer = true
        toolbar.layer?.backgroundColor = nil
        toolbar.setAccessibilityIdentifier("reader.toolbar")

        chapterTitleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        chapterTitleLabel.lineBreakMode = .byTruncatingTail
        chapterTitleLabel.setAccessibilityIdentifier("reader.chapterTitle")
        statusLabel.textColor = .readableSecondaryLabel
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.setAccessibilityIdentifier("reader.status")
        textView.isEditable = false
        textView.isSelectable = true
        textView.onLinkClick = { [weak self] url, linkText in
            self?.onLink(url, linkText) ?? true
        }
        textView.setAccessibilityIdentifier("reader.content")
        textView.font = .systemFont(ofSize: settings.readerPointSize)
        textView.textContainerInset = NSSize(width: 32, height: 24)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        contentScrollView.documentView = textView
        contentScrollView.hasVerticalScroller = true
        headerFill.autoresizingMask = [.width, .height]
        chromeBackground.addSubview(headerFill)
        MacReaderTheme.apply(
            textSettings: ReaderTextSettings(settings: settings),
            surface: view,
            scrollView: contentScrollView,
            textView: textView,
            toolbar: toolbar,
            labels: [bookTitleLabel, chapterTitleLabel, statusLabel],
            headerFill: headerFill
        )

        toolbar.translatesAutoresizingMaskIntoConstraints = false
        chapterTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        contentScrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toolbar)
        view.addSubview(chapterTitleLabel)
        view.addSubview(statusLabel)
        view.addSubview(contentScrollView)
        chromeBackground.material = .headerView
        chromeBackground.blendingMode = .withinWindow
        chromeBackground.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chromeBackground, positioned: .above, relativeTo: contentScrollView)
        for chrome in [toolbar, chapterTitleLabel, statusLabel] {
            view.addSubview(chrome, positioned: .above, relativeTo: chromeBackground)
        }
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            chromeBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chromeBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            chromeBackground.topAnchor.constraint(equalTo: view.topAnchor),
            chromeBackground.bottomAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            chapterTitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 34),
            chapterTitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -34),
            chapterTitleLabel.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 22),
            statusLabel.leadingAnchor.constraint(equalTo: chapterTitleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: chapterTitleLabel.trailingAnchor),
            statusLabel.topAnchor.constraint(equalTo: chapterTitleLabel.bottomAnchor, constant: 8),
            contentScrollView.leadingAnchor.constraint(equalTo: chapterTitleLabel.leadingAnchor),
            contentScrollView.trailingAnchor.constraint(equalTo: chapterTitleLabel.trailingAnchor),
            contentScrollView.topAnchor.constraint(equalTo: chromeBackground.bottomAnchor),
        ])
        installPageIndicator(in: view)
        installResumeFollowingButton()
        loading.configure(in: view, toolbar: toolbar, target: target, retryAction: actions.retryLoading)
        textView.onKeyDown = { [weak self] event in
            self?.onKeyDown(event) ?? false
        }
        textView.onPageTap = { [weak self] forward in
            self?.onPageTap(forward)
            return true
        }
        textView.onBuildSelectionMenu = { [weak self] range in
            self?.onBuildSelectionMenu(range) ?? []
        }
    }

    private func installPageIndicator(in view: NSView) {
        pageIndicator.translatesAutoresizingMaskIntoConstraints = false
        pageIndicator.alignment = .center
        pageIndicator.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        pageIndicator.setAccessibilityIdentifier("reader.pageIndicator")
        pageIndicator.isHidden = true
        view.addSubview(pageIndicator)
        let toSafeArea = contentScrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        contentBottomToSafeArea = toSafeArea
        contentBottomToPageIndicator = contentScrollView.bottomAnchor.constraint(equalTo: pageIndicator.topAnchor, constant: -6)
        NSLayoutConstraint.activate([
            toSafeArea,
            pageIndicator.centerXAnchor.constraint(equalTo: contentScrollView.centerXAnchor),
            pageIndicator.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
        ])
    }

    /// Opens the page of the shown chapter that holds `heading`. Page mask and number follow the scroll.
    func showHeading(_ heading: EbookFulltext.HeadingAnchor) {
        showCharacter(at: heading.location(in: textView.string))
    }

    /// Scrolls to the line, or turns to the page or column pair, that holds the character.
    func showCharacter(at location: Int) {
        guard contentScrollView.documentView === textView,
              let line = MacReaderTextLayout.lineRect(forCharacterAt: location, in: textView) else { return }
        let clipView = contentScrollView.contentView
        let height = clipView.bounds.height
        let lowest = max(0, textView.frame.height - height)
        let top: CGFloat
        if settings.readerLayout != .paginated {
            top = min(line.minY, lowest)
        } else if MacReaderTextLayout.showsColumns(textView) {
            top = (line.minY / height).rounded(.down) * height
        } else {
            top = MacReaderTextLayout.pageStarts(of: textView, viewportHeight: height)
                .last(where: { $0 <= line.minY + 1 }) ?? min(line.minY, lowest)
        }
        clipView.scroll(to: NSPoint(x: 0, y: top))
        contentScrollView.reflectScrolledClipView(clipView)
    }

    /// Visibility follows the reading settings, never the chrome, so hiding the chrome does not reflow the page.
    func setPageIndicatorShown(_ shown: Bool) {
        guard pageIndicator.isHidden == shown else { return }
        pageIndicator.isHidden = !shown
        if shown {
            contentBottomToSafeArea?.isActive = false
            contentBottomToPageIndicator?.isActive = true
        } else {
            contentBottomToPageIndicator?.isActive = false
            contentBottomToSafeArea?.isActive = true
        }
    }

    func setFootnotesAvailable(_ available: Bool) { toolBar?.hasFootnotes = available }

    func setChromeHidden(_ hidden: Bool) {
        // Visibility never participates in the content constraints or text layout.
        for chrome in [toolbar, chapterTitleLabel, statusLabel, chromeBackground] { chrome.isHidden = hidden }
        chromeIsHidden = hidden
        onWindowToolbarChange?()
        updateResumeFollowingButton()
    }

    private var chromeIsHidden = false
    private var offersResumeFollowing = false
    var onResumeFollowing: (() -> Void)?
    private lazy var resumeFollowingButton: NSButton = {
        let label = L10n.string("reader.resumeFollowing")
        let button = MacReaderResumeFollowingButton(
            image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: label) ?? NSImage(),
            target: nil, action: nil)
        button.target = button
        button.action = #selector(MacReaderResumeFollowingButton.pressed)
        button.onPress = { [weak self] in self?.onResumeFollowing?() }
        button.imagePosition = .imageOnly
        button.bezelStyle = .circular
        button.controlSize = .large
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier("reader.resumeFollowing")
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    /// Offered only while a manual move keeps following paused; it shows and hides with the reader chrome.
    func setResumeFollowingOffered(_ offered: Bool) {
        offersResumeFollowing = offered
        updateResumeFollowingButton()
    }

    private func updateResumeFollowingButton() {
        resumeFollowingButton.isHidden = !offersResumeFollowing || chromeIsHidden
    }

    private func installResumeFollowingButton() {
        view.addSubview(resumeFollowingButton, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            resumeFollowingButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            resumeFollowingButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -48),
        ])
    }

    func protectPDFOpeningPosition(_ pdf: PDFView) {
        view.layoutSubtreeIfNeeded()
        guard pdf.document != nil else { return }
        pdf.layoutDocumentView()
        guard let documentView = pdf.documentView, let scroll = documentView.enclosingScrollView,
              scroll.isDescendant(of: pdf) else { return }
        let chrome = chromeBackground.convert(chromeBackground.bounds, to: scroll)
        let coveredHeight = scroll.bounds.intersection(chrome).height
        var insets = scroll.contentInsets
        if coveredHeight > insets.top {
            // Give the first page clearance at the leading scroll boundary. Keep the inset
            // fixed when chrome visibility changes so PDFKit preserves the exact reading offset.
            scroll.automaticallyAdjustsContentInsets = false
            insets.top = coveredHeight
            scroll.contentInsets = insets
        }
        // PDFKit does not always open at the top of the first page, with or without an inset.
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y = clip.isFlipped
            ? documentView.frame.minY - insets.top
            : documentView.frame.maxY - bounds.height + insets.top
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }
}
#endif
