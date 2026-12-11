#if os(macOS)
import AppKit

/// AppKit controls for the shared manual-conversion model.
@MainActor
final class MacConversionForm: NSView {
    let fileLabel = NSTextField(wrappingLabelWithString: "")
    let pickFile = NSButton()
    let pronunciation = NSButton()
    let engine = NSPopUpButton()
    let secondary = NSButton(checkboxWithTitle: L10n.string("convert.allowSecondary"), target: nil, action: nil)
    let voice = NSTextField()
    let language = NSTextField()
    let chapters = NSTextField()
    let chapterScope = NSPopUpButton()
    let chapterFrom = NSPopUpButton()
    let chapterTo = NSPopUpButton()
    private var chapterRangeRows: NSView?
    private var fromMenuKey = -1
    private var toMenuKey = [-1, -1]
    let silenceTrim = NSPopUpButton()
    let clearCache = NSButton(checkboxWithTitle: L10n.string("convert.clearCache"), target: nil, action: nil)
    let forceReprocess = NSButton(checkboxWithTitle: L10n.string("convert.forceReprocess"), target: nil, action: nil)
    let submit = NSButton()
    let addToQueue = NSButton()
    let queueTitle = NSTextField(labelWithString: L10n.string("convert.history"))
    /// One row per queue entry: its text and, unless it is running, a Remove button.
    let queueList = NSStackView()
    let chapterList = NSStackView()
    let cancel = NSButton()
    let status = NSTextField(wrappingLabelWithString: "")
    let failure = NSTextField(wrappingLabelWithString: "")
    let result = NSTextField(wrappingLabelWithString: "")
    let revealResult = NSButton()
    let playResult = NSButton()
    let history = NSButton()
    let addToLibrary = NSButton()
    let exportAudio = NSButton()
    let delivery = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        setAccessibilityIdentifier("convert.screen")
        let title = NSTextField(labelWithString: L10n.string("convert.title"))
        title.font = .boldSystemFont(ofSize: 22)
        configure(pickFile, key: "convert.pickFile", identifier: "convert.pickFile")
        configure(pronunciation, key: "pronunciation.title", identifier: "convert.pronunciation")
        configure(submit, key: "convert.startConversion", identifier: "convert.submit")
        configure(cancel, key: "convert.cancel", identifier: "convert.cancel")
        configure(addToQueue, key: "convert.addToQueue", identifier: "convert.addToQueue")
        addToQueue.toolTip = L10n.string("convert.addToQueueHint")
        queueTitle.font = .boldSystemFont(ofSize: 13)
        chapterList.orientation = .vertical
        chapterList.alignment = .leading
        chapterList.spacing = 4
        chapterList.setAccessibilityIdentifier("convert.runChapters")
        chapterList.setAccessibilityLabel(L10n.string("player.chapters"))
        queueList.orientation = .vertical
        queueList.alignment = .leading
        queueList.spacing = 6
        queueList.setAccessibilityIdentifier("convert.queue")
        queueList.setAccessibilityLabel(L10n.string("convert.history"))
        configure(revealResult, key: "convert.openResult", identifier: "convert.openResult")
        configure(playResult, key: "player.play", identifier: "convert.playResult")
        configure(addToLibrary, key: "convert.addToLibrary", identifier: "convert.addToLibrary")
        configure(exportAudio, key: "convert.export", identifier: "convert.export")
        delivery.setAccessibilityIdentifier("convert.delivery")
        let historyTitle = L10n.string("jobs.title")
        history.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: historyTitle)
        history.imagePosition = .imageOnly
        history.bezelStyle = .texturedRounded
        history.toolTip = historyTitle
        history.setAccessibilityLabel(historyTitle)
        history.setAccessibilityIdentifier("convert.history")
        let header = NSStackView(views: [title, NSView(), history])
        header.orientation = .horizontal
        engine.addItems(withTitles: [L10n.string("convert.usePreferences")]
            + TtsSelection.selectableEngines.map { TtsSelection.displayName(forEngine: $0) ?? $0 })
        engine.setAccessibilityIdentifier("convert.tts.primary")
        engine.setAccessibilityLabel(L10n.string("settings.audioEngineChoice"))
        secondary.setAccessibilityIdentifier("convert.tts.useSecondary")
        configure(voice, key: "convert.voiceOptional", identifier: "convert.voice")
        configure(language, key: "convert.languageOptional", identifier: "convert.language")
        configure(chapters, key: "convert.chapterRangeOptional", identifier: "convert.chapters")
        chapters.placeholderString = L10n.string("convert.chapterRangeHelp")
        chapterScope.addItems(withTitles: [L10n.string("convert.chapters.all"), L10n.string("convert.chapters.range")])
        for (popUp, key, identifier) in [(chapterScope, "convert.chapters.selection", "convert.chapters.scope"),
                                         (chapterFrom, "convert.chapters.from", "convert.chapters.from"),
                                         (chapterTo, "convert.chapters.to", "convert.chapters.to")] {
            popUp.setAccessibilityLabel(L10n.string(key))
            popUp.setAccessibilityIdentifier(identifier)
        }
        chapterFrom.setAccessibilityHelp(L10n.string("convert.chapters.fromHint"))
        chapterTo.setAccessibilityHelp(L10n.string("convert.chapters.toHint"))
        chapterScope.isEnabled = false
        let rangeRows = NSStackView(views: [field(L10n.string("convert.chapters.from"), chapterFrom),
                                            field(L10n.string("convert.chapters.to"), chapterTo)])
        rangeRows.orientation = .vertical
        rangeRows.alignment = .leading
        rangeRows.spacing = 12
        rangeRows.isHidden = true
        chapterRangeRows = rangeRows
        silenceTrim.addItems(withTitles: SilenceTrim.allCases.map(\.title))
        silenceTrim.setAccessibilityIdentifier("convert.silenceTrim")
        silenceTrim.setAccessibilityLabel(L10n.string("silenceTrim.title"))
        let silenceTrimDescription = NSTextField(wrappingLabelWithString: L10n.string("silenceTrim.description"))
        silenceTrimDescription.font = .preferredFont(forTextStyle: .subheadline)
        silenceTrimDescription.textColor = .readableSecondaryLabel
        clearCache.setAccessibilityIdentifier("convert.clearCache")
        forceReprocess.setAccessibilityIdentifier("convert.forceReprocess")
        fileLabel.setAccessibilityIdentifier("convert.selectedFile")
        status.setAccessibilityIdentifier("convert.status")
        failure.setAccessibilityIdentifier("convert.error")
        result.setAccessibilityIdentifier("convert.result")
        failure.textColor = .systemRed
        result.isSelectable = true
        let actions = NSStackView(views: [submit, addToQueue, cancel])
        actions.orientation = .horizontal
        actions.spacing = 12
        let stack = NSStackView(views: [header, fileLabel, pickFile, pronunciation,
            field(L10n.string("settings.audioEngineChoice"), engine), secondary,
            field(L10n.string("convert.voiceOptional"), voice),
            field(L10n.string("convert.languageOptional"), language),
            field(L10n.string("convert.chapters.selection"), chapterScope), rangeRows,
            field(L10n.string("convert.chapterRangeOptional"), chapters),
            field(L10n.string("silenceTrim.title"), silenceTrim), silenceTrimDescription,
            clearCache, forceReprocess, actions, status, failure, result,
            chapterList, queueTitle, queueList, addToLibrary, exportAudio, delivery, playResult, revealResult])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        MacScrollableStack.install(stack, in: self)
        for label in [header, fileLabel, silenceTrimDescription, status, failure, result, delivery] {
            label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        queueList.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        chapterList.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var editableControls: [NSControl] {
        [pickFile, pronunciation, engine, secondary, voice, language, chapters, silenceTrim,
         clearCache, forceReprocess]
    }

    /// Shows the print-dialog style chapter choice: All or Range, with From and To once a range is chosen.
    /// The pull-downs are rebuilt only when the book or the From bound changed.
    func showChapterRange(_ state: ConversionChapterRangeState, enabled: Bool) {
        chapterScope.isEnabled = enabled && state.isAvailable
        chapterScope.selectItem(at: state.mode == .range && state.isAvailable ? 1 : 0)
        let showsRange = state.mode == .range && state.isAvailable
        chapterRangeRows?.isHidden = !showsRange
        guard showsRange else {
            if !state.isAvailable { fromMenuKey = -1; toMenuKey = [-1, -1] }
            return
        }
        if fromMenuKey != state.options.count {
            fillChapterMenu(chapterFrom, with: state.options)
            fromMenuKey = state.options.count
        }
        let toKey = [state.options.count, state.from]
        if toMenuKey != toKey {
            fillChapterMenu(chapterTo, with: state.toOptions)
            toMenuKey = toKey
        }
        chapterFrom.selectItem(withTag: state.from)
        chapterTo.selectItem(withTag: state.to)
        chapterFrom.isEnabled = enabled
        chapterTo.isEnabled = enabled
    }

    private func fillChapterMenu(_ popUp: NSPopUpButton, with options: [ConversionChapterOption]) {
        popUp.removeAllItems()
        for option in options {
            popUp.addItem(withTitle: option.menuTitle)
            popUp.lastItem?.tag = option.position
            popUp.lastItem?.indentationLevel = option.indentation
        }
    }

    private func configure(_ button: NSButton, key: String, identifier: String) {
        button.title = L10n.string(key)
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier(identifier)
    }

    private func configure(_ field: NSTextField, key: String, identifier: String) {
        field.placeholderString = L10n.string(key)
        field.setAccessibilityLabel(L10n.string(key))
        field.setAccessibilityIdentifier(identifier)
    }

    private func field(_ title: String, _ control: NSControl) -> NSView {
        let label = NSTextField(labelWithString: title)
        let row = NSStackView(views: [label, control])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 4
        control.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        return row
    }
}
/// Layout and format choices shown inside the export folder panel.
@MainActor
final class MacExportOptionsView: NSView {
    private let layoutPopUp = NSPopUpButton()
    private let formatPopUp = NSPopUpButton()

    var selectedLayout: ManualConversionDelivery.Layout {
        ManualConversionDelivery.Layout.allCases[layoutPopUp.indexOfSelectedItem]
    }
    var selectedFormat: ManualConversionDelivery.Format {
        ManualConversionDelivery.Format.allCases[formatPopUp.indexOfSelectedItem]
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 76))
        layoutPopUp.addItems(withTitles: ManualConversionDelivery.Layout.allCases.map { L10n.string($0.titleKey) })
        layoutPopUp.setAccessibilityLabel(L10n.string("convert.export.layout"))
        layoutPopUp.setAccessibilityIdentifier("convert.export.layout")
        formatPopUp.addItems(withTitles: ManualConversionDelivery.Format.allCases.map(\.title))
        formatPopUp.setAccessibilityLabel(L10n.string("convert.export.format"))
        formatPopUp.setAccessibilityIdentifier("convert.export.format")
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: L10n.string("convert.export.layout")), layoutPopUp],
            [NSTextField(labelWithString: L10n.string("convert.export.format")), formatPopUp],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
#endif
