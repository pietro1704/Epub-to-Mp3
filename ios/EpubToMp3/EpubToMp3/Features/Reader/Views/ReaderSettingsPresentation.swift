#if os(iOS)
import Combine
import UIKit

@MainActor
final class ReaderSettingsPresentation {
    private let document: ReaderBookDocument
    private let composition: ReaderViewComposition
    private let settings: AppSettings
    private let textPresentation: ReaderTextPresentation
    private let readingPosition: ReaderReadingPosition
    private let isLoading: () -> Bool
    private let applyInterfaceStyle: (UIUserInterfaceStyle) -> Void
    private let present: (UIViewController) -> Void
    private let refreshProbe: () -> Void
    private var settingsUpdateWorkItem: DispatchWorkItem?
    private var settingsCancellable: AnyCancellable?
    private var appearanceAtOpen: Appearance?

    private struct Appearance: Equatable {
        let text: ReaderTextSettings
        let margin: Double
        let layout: ReaderLayout
        let showsNumbers: Bool
        let columns: Int
        let theme: ReaderTheme
        let pageTurn: PageTurnStyle
    }

    init(document: ReaderBookDocument, composition: ReaderViewComposition, settings: AppSettings,
         textPresentation: ReaderTextPresentation, readingPosition: ReaderReadingPosition,
         isLoading: @escaping () -> Bool, applyInterfaceStyle: @escaping (UIUserInterfaceStyle) -> Void,
         present: @escaping (UIViewController) -> Void, refreshProbe: @escaping () -> Void) {
        self.document = document
        self.composition = composition
        self.settings = settings
        self.textPresentation = textPresentation
        self.readingPosition = readingPosition
        self.isLoading = isLoading
        self.applyInterfaceStyle = applyInterfaceStyle
        self.present = present
        self.refreshProbe = refreshProbe
    }

    func observe() {
        settings.isEditingAppearance = false
        settingsCancellable = settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleReaderSettingsUpdate() }
    }

    /// Reader typography/theme/layout controls, presented as a floating
    /// modal sheet (mirrors `presentTOC()` / `showFootnotes()`).
    func presentReaderSettings() {
        settings.useBookScopeByDefault()
        appearanceAtOpen = appearance()
        let controller = ReaderSettingsScreenController(settings: settings, isPDF: composition.contentSurface.kind == .pdf)
        controller.onChange = { [weak self] in
            self?.scheduleReaderSettingsUpdate()
        }
        controller.onDismiss = { [weak self] in
            self?.commitAppearance()
        }
        settings.isEditingAppearance = true
        let navigation = UINavigationController(rootViewController: controller)
        // Changes apply on OK, so OK is the way out.
        navigation.isModalInPresentation = true
        present(navigation)
    }

    /// OK: fade the text out to the bare background, lay it out once with the new settings, fade it back in.
    private func commitAppearance() {
        let content = composition.scrollView
        settings.isEditingAppearance = false
        guard appearanceAtOpen != appearance() else {
            settings.objectWillChange.send()
            refreshProbe()
            return
        }
        UIView.animate(withDuration: 0.15, animations: { content.alpha = 0 }, completion: { [weak self] _ in
            guard let self else { return }
            self.applyReaderColors()
            if self.composition.contentSurface.kind == .pdf || self.isLoading()
                || (self.document.fulltext == nil && self.document.activePreparedChapter == nil) {
                self.scheduleReaderSettingsUpdate()
            } else {
                self.applyReaderSettingsImmediately()
            }
            // Everything else that waited for OK (bars, shell) catches up.
            self.settings.objectWillChange.send()
            UIView.animate(withDuration: 0.2, animations: { content.alpha = 1 },
                           completion: { [weak self] _ in self?.refreshProbe() })
        })
    }

    private func appearance() -> Appearance {
        Appearance(text: ReaderTextSettings(settings: settings), margin: settings.readerMargin,
                   layout: settings.readerLayout, showsNumbers: settings.readerShowPageNumbers,
                   columns: settings.readerColumns, pageTurn: settings.pageTurnStyle,
                   theme: settings.readerTheme)
    }

    func scheduleReaderSettingsUpdate() {
        guard !settings.isEditingAppearance else { return }
        if composition.contentSurface.kind == .pdf {
            applyReaderColors()
            textPresentation.applyReaderLayoutMode()
            composition.contentSurface.applyPDFSettings(settings)
            composition.pageIndicator.isHidden = !settings.readerShowPageNumbers
            return
        }
        guard !isLoading(), document.fulltext != nil || document.activePreparedChapter != nil else {
            applyReaderColors()
            return
        }
        settingsUpdateWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.applyReaderSettingsImmediately()
        }
        settingsUpdateWorkItem = workItem
        // UISlider can emit many values in one drag. Coalesce them to a
        // display-friendly cadence so typography updates stay live without
        // making the control itself lose its gesture.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50), execute: workItem)
    }

    private func applyReaderSettingsImmediately() {
        let readingAnchor = readingPosition.captureReadingAnchor()
        readingPosition.forgetViewportOffsets()
        // Typography and margins can make a formerly oversized protected
        // fragment fit again. Re-evaluate against the final new viewport.
        textPresentation.forcesScrollingForOversizedFragment = false
        let nextTextSettings = ReaderTextSettings(settings: settings)
        let needsTextRerender = textPresentation.lastRenderedTextSettings != nextTextSettings
        let preservesRawOffset = textPresentation.lastRenderedTextSettings?.hasSameGeometry(as: nextTextSettings) == true
            && textPresentation.lastRenderedGeometry?.margin == settings.readerMargin
            && textPresentation.lastRenderedGeometry?.layout == settings.readerLayout
            && textPresentation.lastRenderedGeometry?.showsNumbers == settings.readerShowPageNumbers
        applyReaderColors()
        textPresentation.applyReaderLayoutMode()
        textPresentation.applyReaderMargins()
        composition.view.setNeedsLayout()
        composition.view.layoutIfNeeded()
        if needsTextRerender {
            textPresentation.showChapter(document.selectedChapter)
        } else {
            textPresentation.updateTextHeightForCurrentLayout()
        }
        composition.view.layoutIfNeeded()
        readingPosition.restoreReadingAnchor(readingAnchor, preservingViewportOffset: preservesRawOffset)
        textPresentation.lastRenderedGeometry = (settings.readerMargin, settings.readerLayout, settings.readerShowPageNumbers)
        textPresentation.updatePageIndicator()
        readingPosition.persistReadingProgress()
    }

    func applyReaderColors() {
        let style: UIUserInterfaceStyle
        switch settings.readerPreferredColorScheme {
        case .dark: style = .dark
        case .light: style = .light
        case nil: style = .unspecified
        }
        applyInterfaceStyle(style)
        let colors = settings.readerColors
        composition.view.backgroundColor = colors.background
        composition.view.tintColor = colors.link
        composition.scrollView.backgroundColor = colors.background
        composition.textView.backgroundColor = colors.background
        composition.textView.linkTextAttributes = settings.readerTheme != .light || settings.readerOverrideColours
            ? [.foregroundColor: colors.link, .underlineStyle: NSUnderlineStyle.single.rawValue]
            : [:]
        composition.loadingContainer.backgroundColor = colors.background
        composition.loadingStatusLabel.textColor = colors.foreground.withAlphaComponent(0.75)
        composition.pageIndicator.apply(ReaderPageIndicatorStyle.appearance(background: colors.background, foreground: colors.foreground))
        composition.pageOverflowGuard.backgroundColor = colors.background
        composition.pageUnderflowGuard.backgroundColor = colors.background
    }

}
#endif
