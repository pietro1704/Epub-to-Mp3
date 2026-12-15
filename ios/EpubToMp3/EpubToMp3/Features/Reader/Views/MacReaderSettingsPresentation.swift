#if os(macOS)
import AppKit
import PDFKit
import Combine

/// A scroll view opens an unflipped document at its bottom.
private final class TopAnchoredStackView: NSStackView {
    override var isFlipped: Bool { true }
}

@MainActor
final class MacReaderSettingsPresentation: NSObject, NSPopoverDelegate {
    private let settings: AppSettings
    private let settingsPopover: NSPopover
    private weak var pageNumbersToggle: NSButton?
    private var pageTurnControls: [NSView] = []
    private let bookPreferences: BookReadingPreferencesStore

    /// The page behind the popover, faded out while OK lays it out again.
    private let content: () -> NSView?
    /// Set while the popover is open and something in it changed.
    private var editing: AnyCancellable?
    private var appearanceAtOpen: ReaderAppearanceSnapshot?

    init(settings: AppSettings, popover: NSPopover, bookPreferences: BookReadingPreferencesStore = .shared,
         content: @escaping () -> NSView? = { nil }) {
        self.settings = settings
        self.content = content
        settingsPopover = popover
        self.bookPreferences = bookPreferences
        super.init()
    }

    /// Builds the popover content without showing it.
    func prepareForTesting() { configureSettingsPopover() }

    /// The mode on top (default for every book, or this book only) and, with a book open, the choice to keep
    /// these settings for this book only.
    private func scopeViews() -> [NSView] {
        let mode = NSTextField(labelWithString: L10n.string(settings.readingPreferenceModeTitleKey))
        mode.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        mode.setAccessibilityIdentifier("readerSettings.scope.mode")
        guard settings.isInBookScope else { return [mode] }
        let hint = NSTextField(wrappingLabelWithString: L10n.string(settings.readingPreferenceModeHintKey))
        hint.font = .preferredFont(forTextStyle: .caption1)
        hint.textColor = .readableSecondaryLabel
        hint.preferredMaxLayoutWidth = 230
        let bookOnly = NSButton(checkboxWithTitle: L10n.string("readerSettings.scope.toggle"), target: self,
                                action: #selector(scopeChanged(_:)))
        bookOnly.state = settings.isBookSpecific ? .on : .off
        bookOnly.setAccessibilityIdentifier("readerSettings.scope.bookOnly")
        return [mode, hint, bookOnly]
    }

    @objc private func scopeChanged(_ sender: NSButton) {
        if sender.state == .on { settings.useOnlyForThisBook(store: bookPreferences) }
        else { settings.useDefaultForThisBook(store: bookPreferences) }
        // The controls show the values of the new mode.
        configureSettingsPopover()
    }

    private func configureSettingsPopover() {
        let font = NSPopUpButton()
        ReaderFontCatalog.configure(font, selected: settings.selectedReaderFontFamily)
        font.setAccessibilityLabel(L10n.string("reader.font"))
        font.setAccessibilityIdentifier("readerSettings.font")
        font.target = self
        font.action = #selector(fontChanged(_:))

        let theme = NSPopUpButton()
        theme.addItems(withTitles: ReaderTheme.allCases.map(\.displayName))
        theme.selectItem(at: ReaderTheme.allCases.firstIndex(of: settings.readerTheme) ?? 0)
        theme.setAccessibilityLabel(L10n.string("reader.theme"))
        theme.setAccessibilityIdentifier("readerSettings.theme")
        theme.target = self
        theme.action = #selector(themeChanged(_:))

        let layout = NSPopUpButton()
        layout.addItems(withTitles: ReaderLayout.allCases.map(\.displayName))
        layout.selectItem(at: ReaderLayout.allCases.firstIndex(of: settings.readerLayout) ?? 0)
        layout.setAccessibilityLabel(L10n.string("reader.layout"))
        layout.setAccessibilityIdentifier("readerSettings.layout")
        layout.target = self
        layout.action = #selector(layoutChanged(_:))

        let sizeControl = MacPointPresetControl(presets: PointPresetScale.font,
            current: Double(settings.readerPointSize), title: L10n.string("settings.fontSize"),
            identifier: "readerSettings.fontSize") { [weak settings] value in
                settings?.readerFontSize = PointPresetScale.nearestIndex(to: value, in: PointPresetScale.font)
            }
        let alignment = NSPopUpButton()
        alignment.addItems(withTitles: ReaderTextAlignment.allCases.map(\.displayName))
        alignment.selectItem(at: ReaderTextAlignment.allCases.firstIndex(of: settings.readerTextAlignment) ?? 0)
        alignment.setAccessibilityLabel(L10n.string("readerSettings.alignment"))
        alignment.setAccessibilityIdentifier("readerSettings.alignment")
        alignment.target = self
        alignment.action = #selector(alignmentChanged(_:))
        let lineSpacing = MacPointPresetControl(presets: PointPresetScale.lineSpacing,
            current: settings.readerLineSpacing, title: L10n.string("readerSettings.lineSpacing"),
            identifier: "readerSettings.lineSpacing") { [weak settings] in settings?.readerLineSpacing = $0 }
        let margin = MacPointPresetControl(presets: PointPresetScale.macMargin,
            current: settings.readerMargin, title: L10n.string("reader.margins"),
            identifier: "readerSettings.margin") { [weak settings] in settings?.readerMargin = $0 }
        let kerning = MacPointPresetControl(presets: PointPresetScale.macKerning,
            current: settings.readerLetterSpacing, title: L10n.string("reader.kerning"),
            identifier: "readerSettings.kerning") { [weak settings] in settings?.readerLetterSpacing = $0 }

        let pageNumbers = NSButton(checkboxWithTitle: L10n.string("readerSettings.showPageNumbers"), target: self,
                                   action: #selector(pageNumbersChanged(_:)))
        pageNumbers.state = settings.readerShowPageNumbers ? .on : .off
        pageNumbers.setAccessibilityIdentifier("readerSettings.showPageNumbers")
        pageNumbers.isHidden = settings.readerLayout != .paginated
        pageNumbersToggle = pageNumbers

        let pageTurn = NSPopUpButton()
        pageTurn.addItems(withTitles: PageTurnStyle.allCases.map(\.displayName))
        pageTurn.selectItem(at: PageTurnStyle.allCases.firstIndex(of: settings.pageTurnStyle) ?? 0)
        pageTurn.setAccessibilityLabel(L10n.string("readerSettings.pageTurnStyle"))
        pageTurn.setAccessibilityIdentifier("readerSettings.pageTurnStyle")
        pageTurn.target = self
        pageTurn.action = #selector(pageTurnChanged(_:))
        pageTurnControls = [label("readerSettings.pageTurnStyle"), pageTurn]
        pageTurnControls.forEach { $0.isHidden = settings.readerLayout != .paginated }

        let columns = NSPopUpButton()
        columns.addItems(withTitles: ["1", "2", "3", "4"])
        columns.selectItem(withTitle: String(settings.readerColumns))
        columns.setAccessibilityLabel(L10n.string("reader.columns"))
        columns.setAccessibilityIdentifier("readerSettings.columns")
        columns.target = self
        columns.action = #selector(columnsChanged(_:))

        let stack = TopAnchoredStackView(views: scopeViews() + [label("reader.font"), font, sizeControl, label("reader.theme"), theme, label("reader.layout"), layout] + pageTurnControls + [pageNumbers, label("readerSettings.alignment"), alignment, label("readerSettings.lineSpacing"), lineSpacing, label("reader.margins"), margin, label("reader.kerning"), kerning, label("reader.columns"), columns] + bookResumeRewindViews())
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        // A leading-aligned stack gives a slider no width of its own.
        for control in [sizeControl, lineSpacing, margin, kerning] {
            control.widthAnchor.constraint(equalToConstant: 232).isActive = true
        }
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = stack
        scrollView.drawsBackground = false
        let ok = NSButton(title: L10n.string("common.ok"), target: self, action: #selector(confirm(_:)))
        ok.keyEquivalent = "\r"
        ok.setAccessibilityIdentifier("readerSettings.ok")
        // Below the scroll view, so OK is visible without scrolling.
        let panel = NSStackView(views: [scrollView, ok])
        panel.orientation = .vertical
        panel.spacing = 8
        panel.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        // A scroll view has no size of its own, and the stack collapses it to nothing.
        NSLayoutConstraint.activate([scrollView.widthAnchor.constraint(equalToConstant: 260),
                                     scrollView.heightAnchor.constraint(equalToConstant: 370)])
        let controller = NSViewController()
        controller.view = panel
        settingsPopover.contentViewController = controller
        settingsPopover.contentSize = NSSize(width: 260, height: 420)
        // Changes apply on OK, so OK is the way out.
        settingsPopover.behavior = .applicationDefined
        settingsPopover.delegate = self
    }

    /// The open book's own resume rewinds, each with "Use default" first (RESUME-REWIND-PER-BOOK).
    private func bookResumeRewindViews() -> [NSView] {
        guard settings.isInBookScope else { return [] }
        return PlaybackResumeRewind.Length.allCases.flatMap { length -> [NSView] in
            let options = settings.bookResumeRewindOptions(length)
            guard !options.isEmpty else { return [] }
            let popup = NSPopUpButton()
            popup.addItems(withTitles: options.map(\.0))
            popup.selectItem(at: options.firstIndex { $0.1 == settings.bookResumeRewindSeconds(length) } ?? 0)
            popup.tag = PlaybackResumeRewind.Length.allCases.firstIndex(of: length) ?? 0
            popup.setAccessibilityLabel(L10n.string(length.titleKey))
            popup.setAccessibilityIdentifier("readerSettings.resumeRewind." + length.rawValue)
            popup.target = self
            popup.action = #selector(bookResumeRewindChanged(_:))
            return [label(length.titleKey), popup]
        }
    }

    @objc private func bookResumeRewindChanged(_ sender: NSPopUpButton) {
        let lengths = PlaybackResumeRewind.Length.allCases
        guard lengths.indices.contains(sender.tag) else { return }
        let options = settings.bookResumeRewindOptions(lengths[sender.tag])
        guard options.indices.contains(sender.indexOfSelectedItem) else { return }
        settings.setBookResumeRewindSeconds(options[sender.indexOfSelectedItem].1, for: lengths[sender.tag])
    }

    private func label(_ key: String) -> NSTextField {
        let field = NSTextField(labelWithString: L10n.string(key))
        field.setAccessibilityRole(.staticText)
        return field
    }

    func showSettings(_ sender: NSButton) {
        settings.useBookScopeByDefault(store: bookPreferences)
        settings.isEditingAppearance = true
        appearanceAtOpen = ReaderAppearanceSnapshot(settings: settings)
        editing = settings.objectWillChange.sink { _ in }
        configureSettingsPopover()
        settingsPopover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func confirm(_ sender: NSButton) {
        settingsPopover.performClose(sender)
        commitAppearance()
    }

    /// Also covers a popover closed by the reader itself, so no change is ever left unapplied.
    func popoverDidClose(_ notification: Notification) { commitAppearance() }

    /// OK: fade the text out to the bare background, lay it out once with the new settings, fade it back in.
    private func commitAppearance() {
        guard editing != nil else { return }
        editing = nil
        guard appearanceAtOpen != ReaderAppearanceSnapshot(settings: settings), let page = content() else {
            settings.isEditingAppearance = false
            settings.objectWillChange.send()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            page.animator().alphaValue = 0
        }, completionHandler: { [self] in
            MainActor.assumeIsolated {
                self.settings.isEditingAppearance = false
                self.settings.objectWillChange.send()
                // The reader lays out on the next main-queue turn; fade in after it.
                DispatchQueue.main.async {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.2
                        page.animator().alphaValue = 1
                    }
                }
            }
        })
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let family = ReaderFontFamily(rawValue: key) else { return }
        settings.readerFontFamily = family
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        settings.readerTheme = ReaderTheme.allCases[sender.indexOfSelectedItem]
    }

    @objc private func layoutChanged(_ sender: NSPopUpButton) {
        let selected = ReaderLayout.allCases[sender.indexOfSelectedItem]
        settings.readerLayout = selected
        pageNumbersToggle?.isHidden = selected != .paginated
        pageTurnControls.forEach { $0.isHidden = selected != .paginated }
    }

    @objc private func alignmentChanged(_ sender: NSPopUpButton) {
        settings.readerTextAlignment = ReaderTextAlignment.allCases[sender.indexOfSelectedItem]
    }

    @objc private func pageTurnChanged(_ sender: NSPopUpButton) {
        settings.pageTurnStyle = PageTurnStyle.allCases[sender.indexOfSelectedItem]
    }

    @objc private func pageNumbersChanged(_ sender: NSButton) {
        settings.readerShowPageNumbers = sender.state == .on
    }

    @objc private func columnsChanged(_ sender: NSPopUpButton) {
        settings.readerColumns = Int(sender.titleOfSelectedItem ?? "1") ?? 1
    }


}
#endif
