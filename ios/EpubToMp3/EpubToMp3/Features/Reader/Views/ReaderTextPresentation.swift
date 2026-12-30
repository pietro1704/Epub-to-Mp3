#if os(iOS)
import UIKit

/// Owns chapter mounting and the final viewport's measured text facts. TextKit
/// boundaries and masks remain delegated to the one ReaderTextViewport.
@MainActor
final class ReaderTextPresentation {
    private let document: ReaderBookDocument
    private let composition: ReaderViewComposition
    private let settings: AppSettings
    private let location: ReaderLocation
    private let player: AudioPlayer
    private let preparedRenderer: PreparedChapterRenderer
    private let preparedPresentation: ReaderPreparedPresentation
    private let readingPosition: ReaderReadingPosition
    private let annotations: ReaderAnnotationsPresentation
    private let diagnostics: ReaderDiagnosticsPresentation
    private let onFootnotesAvailabilityChanged: (Bool) -> Void
    private let applyColors: () -> Void
    private let showError: (String) -> Void
    private let completeLoading: () -> Void
    private let observeOpenStage: (String) -> Void
    var chromeHidden = false
    private var lastAppliedViewportConfiguration: ReaderViewportConfiguration?
    private(set) var paginatedPageOffsets: [CGFloat] = [0]
    private(set) var paginatedLayoutResult: ReaderPaginatedTextLayout.Result?
    var forcesScrollingForOversizedFragment = false
    private var lastPaginatedViewportSize: CGSize = .zero
    private var lastScrollingViewportSize: CGSize = .zero
    private(set) var lastRenderedTextSettings: ReaderTextSettings?
    var lastRenderedGeometry: (margin: Double, layout: ReaderLayout, showsNumbers: Bool)?
    var uiTestPageNumber: Int?
    private var needsTextLayoutRefresh = false
    private struct FitKey: Equatable { let width: CGFloat; let height: CGFloat? }
    private var lastInlineImageFit: FitKey?

    /// Whole-book scrolling: neighbouring chapters mounted around the active one.
    private lazy var continuous = ReaderContinuousScroll(
        scrollView: composition.scrollView,
        textView: composition.textView,
        chapterCount: { [weak self] in self?.document.fulltext?.chapters.count ?? 0 },
        render: { [weak self] in self?.renderNeighbour($0) },
        activated: { [weak self] in self?.continuousDidActivate($0) }
    ).clearing { [weak composition] in composition?.topBarOverlap() ?? 0 }

    var isContinuousMode: Bool {
        settings.readerLayout.scrollsAcrossChapters && document.fulltext != nil
            && composition.contentSurface.kind == .text
    }
    var mountedContinuousChapters: [Int] { continuous.mountedChapters }

    var isPaginatedMode: Bool {
        settings.readerLayout == .paginated && !forcesScrollingForOversizedFragment
    }

    /// The user chose pages but this chapter had to be presented as a continuous scroll.
    var isScrollingFallback: Bool {
        settings.readerLayout == .paginated && forcesScrollingForOversizedFragment
    }

    var hasMeasuredTextLayout: Bool {
        let height = composition.textViewport.facts.contentHeight
        return composition.textView.attributedText.length > 0
            && composition.textView.bounds.width > 1 && height > 0
            && abs(composition.textView.bounds.height - height) <= 0.5
    }
    private var isUITestFixture: Bool { ProcessInfo.processInfo.arguments.contains("-uiTestFixture") }

    init(document: ReaderBookDocument, composition: ReaderViewComposition, settings: AppSettings,
         player: AudioPlayer, renderer: PreparedChapterRenderer, preparedPresentation: ReaderPreparedPresentation,
         readingPosition: ReaderReadingPosition, annotations: ReaderAnnotationsPresentation,
         diagnostics: ReaderDiagnosticsPresentation, stageObserver: (@Sendable (String, UInt64) -> Void)?,
         onFootnotesAvailabilityChanged: @escaping (Bool) -> Void = { _ in },
         applyColors: @escaping () -> Void, showError: @escaping (String) -> Void,
         completeLoading: @escaping () -> Void) {
        self.document = document
        self.composition = composition
        self.settings = settings
        self.location = readingPosition.playback.location
        self.player = player
        preparedRenderer = renderer
        self.preparedPresentation = preparedPresentation
        self.readingPosition = readingPosition
        self.annotations = annotations
        self.diagnostics = diagnostics
        self.onFootnotesAvailabilityChanged = onFootnotesAvailabilityChanged
        self.applyColors = applyColors
        self.showError = showError
        self.completeLoading = completeLoading
        observeOpenStage = { stageObserver?($0, DispatchTime.now().uptimeNanoseconds) }
    }

    private func publishTitles(_ payload: EbookFulltext) {
        for chapter in payload.chapters {
            player.updateReaderChapterTitle(chapter.displayTitle, for: chapter.zeroBasedEpubIndex)
        }
    }

    func applyReaderLayoutMode() {
        let configuration = ReaderViewportConfiguration.resolve(
            layout: composition.contentSurface.kind == .pdf ? .paginated : settings.readerLayout,
            chromeHidden: false,
            showsPageNumbers: settings.readerShowPageNumbers
        )
        let allowsTextScrolling = configuration.allowsVerticalScrolling
        composition.scrollView.isScrollEnabled = allowsTextScrolling
        composition.scrollView.panGestureRecognizer.isEnabled = allowsTextScrolling
        composition.scrollView.alwaysBounceVertical = allowsTextScrolling
        composition.scrollView.alwaysBounceHorizontal = false
        composition.scrollView.isDirectionalLockEnabled = configuration.locksScrollDirection
        composition.textView.isScrollEnabled = false
        composition.textView.panGestureRecognizer.isEnabled = false
        composition.pageIndicator.isHidden = chromeHidden || !configuration.showsPageIndicator
        composition.pageIndicator.alpha = composition.pageIndicator.isHidden ? 0 : 1
        guard configuration != lastAppliedViewportConfiguration else { return }
        lastAppliedViewportConfiguration = configuration
        composition.textView.textContainer.widthTracksTextView = !configuration.usesPaginatedTextHeight
        composition.textView.textContainer.heightTracksTextView = false
        composition.paginatedTextHeightConstraint.isActive = configuration.usesPaginatedTextHeight
        composition.scrollingTextHeightConstraint.isActive = !configuration.usesPaginatedTextHeight
        // Text container padding already provides the reading gutter. Keep
        // the scroll viewport on the safe-area edge in both chrome states so
        // the first line can never be clipped by an outer 8pt gap.
        composition.scrollTopToSafeArea.constant = 0
        composition.scrollBottomToPageIndicator.constant = 0
        composition.scrollBottomToSafeArea.constant = 0
        NSLayoutConstraint.deactivate([
            composition.scrollTopToSafeArea,
            composition.scrollTopToRoot,
            composition.scrollBottomToPageIndicator,
            composition.scrollBottomToSafeArea,
            composition.scrollBottomToRoot,
        ])
        if configuration.usesScreenEdges {
            NSLayoutConstraint.activate([composition.scrollTopToRoot, composition.scrollBottomToRoot])
        } else {
            // With the page indicator shown the text area ends where its reserved strip begins.
            NSLayoutConstraint.activate([composition.scrollTopToSafeArea,
                configuration.showsPageIndicator ? composition.scrollBottomToPageIndicator : composition.scrollBottomToSafeArea])
        }
        // The sideways pan recognizer owns the chapter swipe: a UISwipe recognizer starves behind the scroll view's pan.
        composition.forwardChapterSwipe.isEnabled = false
        composition.backwardChapterSwipe.isEnabled = false
        lastPaginatedViewportSize = .zero
        lastScrollingViewportSize = .zero
        if !isContinuousMode { continuous.disable() }
    }

    func applyReaderMargins() {
        let margin = CGFloat(ReaderLayoutMetrics.clampedMargin(settings.readerMargin))
        composition.contentSurface.setTextMargins(margin)
    }

    func fitInlineImagesToTextViewport() {
        guard !composition.textView.isHidden, composition.textView.bounds.width > 0 else { return }
        let availableWidth = max(
            1,
            composition.textView.bounds.width - composition.textView.textContainerInset.left - composition.textView.textContainerInset.right
        )
        let displayScale = composition.view.window?.screen.scale ?? UIScreen.main.scale
        let viewportWidth = (availableWidth * displayScale).rounded() / displayScale
        // A page holds one image at most this tall (with room for its line); only paginated layout needs the cap.
        let inset = composition.textView.textContainerInset
        let usablePage = composition.scrollView.bounds.height - inset.top - inset.bottom
        let maximumHeight: CGFloat? = settings.readerLayout == .paginated && usablePage > 1
            ? (usablePage * 0.9 * displayScale).rounded(.down) / displayScale : nil
        let fitKey = FitKey(width: viewportWidth, height: maximumHeight)
        guard lastInlineImageFit != fitKey else { return }
        lastInlineImageFit = fitKey
        guard let fitted = ReaderInlineImageLayout.fitting(
            composition.textView.attributedText,
            maximumWidth: viewportWidth,
            maximumHeight: maximumHeight
        ) else { return }
        composition.textView.attributedText = fitted
        // Resized images can make a chapter paginable that was measured while they were still too tall.
        forcesScrollingForOversizedFragment = false
        requestTextLayoutRefresh()
    }

    func showUITestFixture() {
        let payload = EbookFulltext(
            jobId: "ui-test-job",
            bookTitle: document.book.resolvedTitle,
            bookAuthor: document.book.author,
            chapters: [
                .init(index: 1, name: "Chapter One", text: String(repeating: "Test reader content. ", count: 300), html: nil, css: nil, charCount: 6300, segments: nil),
                .init(index: 2, name: "Chapter Two", text: String(repeating: "Second chapter content. ", count: 300), html: nil, css: nil, charCount: 7200, segments: nil),
                .init(index: 3, name: "Chapter Three", text: String(repeating: "Third chapter content. ", count: 300), html: nil, css: nil, charCount: 6900, segments: nil),
                .init(index: 4, name: "Chapter Four", text: String(repeating: "Fourth chapter content. ", count: 300), html: nil, css: nil, charCount: 7200, segments: nil),
            ]
        )
        document.fulltext = payload
        publishTitles(document.fulltext ?? payload)
        showChapter(0)
    }

    func showChapter(_ index: Int, preparedRendering: NSAttributedString? = nil) {
        guard let chapter = document.fulltext?.chapters[safe: index]
            ?? (document.activePreparedChapter?.chapterOrdinal == index ? document.activePreparedChapter?.chapter : nil) else { return }
        // A neighbour that is already mounted becomes the active chapter in place, without a visible jump.
        if isContinuousMode, preparedRendering == nil, continuous.activateMounted(index) { return }
        applyColors()
        readingPosition.forgetViewportOffsets()
        paginatedLayoutResult = nil
        composition.textViewport.resetForChapter()
        // The fallback belongs to a single measured chapter and viewport.
        // A new chapter must always be allowed to attempt canonical paging.
        forcesScrollingForOversizedFragment = false
        let epubIndex = ReaderPlaybackAnchor.epubIndex(
            forReaderPosition: index,
            in: document.fulltext?.chapters ?? []
        ) ?? chapter.zeroBasedEpubIndex
        location.setReaderAnchor(chapter: epubIndex, pageRatio: 0)
        player.updateReaderChapterTitle(chapter.displayTitle, for: chapter.zeroBasedEpubIndex)
        synchronizeChromeVisibility()

        composition.contentSurface.mount(.text)
        if isContinuousMode { continuous.begin(active: index) } else { continuous.disable() }
        applyReaderLayoutMode()
        let rendered: NSAttributedString?
        if let preparedRendering {
            observeOpenStage("prepared_render_reused")
            rendered = preparedRendering
        } else {
            observeOpenStage("prepared_render_generated")
            rendered = preparedRenderer.render(bookID: document.book.id, chapterIndex: index, chapter: chapter,
                textSettings: ReaderTextSettings(settings: settings), fontDirectoryURL: document.registeredFontURLs.first?.deletingLastPathComponent())
        }
        if let rendered, rendered.length > 0 {
            composition.textView.attributedText = rendered
        } else {
            let fallbackText = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? EpubHtmlRenderer.plainText(from: chapter.html ?? "")
                : chapter.text
            composition.textView.text = fallbackText
            composition.textView.textColor = settings.readerColors.foreground
            let font = ReaderFontCatalog.font(for: settings.readerOverrideFontFamily ? settings.readerFontFamily : .original,
                size: settings.readerPointSize)
            composition.textView.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: font)
        }
        // Importing HTML spins the run loop: a layout pass inside it fits the previous chapter's text and
        // records the size. Forget that size only now, so the new chapter's pictures are fitted too.
        lastInlineImageFit = nil
        requestTextLayoutRefresh()
        annotations.repaintSavedHighlights(chapterIndex: index)
        if isUITestFixture {
            uiTestPageNumber = 1
        } else {
            uiTestPageNumber = nil
        }
        lastRenderedTextSettings = ReaderTextSettings(settings: settings)
        lastRenderedGeometry = (settings.readerMargin, settings.readerLayout, settings.readerShowPageNumbers)
        updatePageIndicator()
        diagnostics.updateFlickerProbe()
        onFootnotesAvailabilityChanged(chapter.footnotes?.isEmpty == false)
    }

    /// Chapter rendering and page transitions can temporarily rebuild or
    /// snapshot the reader hierarchy. Re-apply the user's chrome preference
    /// so navigation never changes whether the controls are visible.
    func synchronizeChromeVisibility() {
        let configuration = ReaderViewportConfiguration.resolve(
            layout: composition.contentSurface.kind == .pdf ? .paginated : settings.readerLayout,
            chromeHidden: chromeHidden,
            showsPageNumbers: settings.readerShowPageNumbers
        )
        composition.pageIndicator.isHidden = !configuration.showsPageIndicator
        composition.pageIndicator.alpha = configuration.showsPageIndicator ? 1 : 0
    }

    func updatePageIndicator() {
        if let pdf = composition.contentSurface.pdfPresentation { pdf.refreshPosition(); return }
        guard composition.scrollView.bounds.height > 0 else {
            composition.pageIndicator.text = L10n.string("reader.pageOf", 1, 1)
            return
        }
        composition.textViewport.updateIndicator(testPage: isUITestFixture ? uiTestPageNumber : nil)
        DeviceLog.readerPage(composition.pageIndicator.text)
    }

    func updatePaginatedTextHeight() -> Bool {
        guard isPaginatedMode else { return false }
        guard let facts = composition.textViewport.presentPaginated(
            preservingRawOffset: readingPosition.isViewportTransitioning ? readingPosition.pendingViewportAnchor?.viewportOffset : nil
        ) else {
            return false
        }
        if facts.requiresScrollingFallback {
            forcesScrollingForOversizedFragment = true
            paginatedLayoutResult = nil
            return updateScrollingTextHeight()
        }
        forcesScrollingForOversizedFragment = false
        paginatedLayoutResult = facts.layoutResult
        paginatedPageOffsets = facts.canonicalPageOffsets
        diagnostics.updatePaginationProbe(layoutResult: paginatedLayoutResult, pageOffsets: paginatedPageOffsets, chromeHidden: chromeHidden)
        return true
    }


    /// TextKit can only start a page on a line boundary; a variable-height
    /// paragraph can still leave the next line crossing the physical bottom
    /// edge. Cover exactly that incomplete remainder, preserving every glyph
    /// on the next page instead of ever showing a chopped line.
    func updatePageOverflowGuard() {
        composition.textViewport.updateMasks(
            background: settings.readerColors.background,
            paginated: isPaginatedMode
        )
    }

    func updateScrollingTextHeight() -> Bool {
        let preservesOversizedFragmentFallback = forcesScrollingForOversizedFragment
        guard let facts = composition.textViewport.presentScrolling() else { return false }
        paginatedPageOffsets = [0]
        paginatedLayoutResult = nil
        forcesScrollingForOversizedFragment = preservesOversizedFragmentFallback || facts.requiresScrollingFallback
        if isContinuousMode {
            continuous.refresh(activeHeight: facts.contentHeight, textWidth: composition.textView.bounds.width)
        }
        return true
    }

    /// Narration follow for a mounted neighbour: nil leaves the existing active-chapter check in charge.
    func continuousNeighbourSpokenLineIsVisible(chapter: Int, characterOffset: (String) -> Int) -> Bool? {
        isContinuousMode ? continuous.neighbourSpokenLineIsVisible(chapter: chapter, characterOffset: characterOffset) : nil
    }

    /// Every scroll tick: leaving the active chapter hands the main view to the chapter now under the viewport top.
    func continuousScrollDidScroll() { if isContinuousMode { continuous.didScroll() } }

    /// Scroll end: make the chapter under the viewport the active one before the position is persisted.
    func settleContinuousScroll() { if isContinuousMode { continuous.settle() } }

    private func continuousDidActivate(_ index: Int) {
        guard let chapter = document.fulltext?.chapters[safe: index] else { return }
        document.selectedChapter = index
        lastInlineImageFit = nil
        let epubIndex = ReaderPlaybackAnchor.epubIndex(
            forReaderPosition: index, in: document.fulltext?.chapters ?? []) ?? chapter.zeroBasedEpubIndex
        location.setReaderAnchor(chapter: epubIndex, pageRatio: 0)
        player.updateReaderChapterTitle(chapter.displayTitle, for: chapter.zeroBasedEpubIndex)
        annotations.repaintSavedHighlights(chapterIndex: index)
        onFootnotesAvailabilityChanged(chapter.footnotes?.isEmpty == false)
        _ = updateScrollingTextHeight()
        fitInlineImagesToTextViewport()
        diagnostics.updateFlickerProbe()
    }

    /// A neighbour is rendered exactly like the active chapter, at the same width.
    private func renderNeighbour(_ index: Int) -> NSAttributedString? {
        guard let chapter = document.fulltext?.chapters[safe: index] else { return nil }
        let rendered = preparedRenderer.render(bookID: document.book.id, chapterIndex: index, chapter: chapter,
            textSettings: ReaderTextSettings(settings: settings), fontDirectoryURL: document.registeredFontURLs.first?.deletingLastPathComponent())
        let base: NSAttributedString
        if let rendered, rendered.length > 0 {
            base = rendered
        } else {
            let text = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? EpubHtmlRenderer.plainText(from: chapter.html ?? "") : chapter.text
            let font = ReaderFontCatalog.font(for: settings.readerOverrideFontFamily ? settings.readerFontFamily : .original,
                size: settings.readerPointSize)
            base = NSAttributedString(string: text, attributes: [
                .font: UIFontMetrics(forTextStyle: .body).scaledFont(for: font),
                .foregroundColor: settings.readerColors.foreground,
            ])
        }
        let inset = composition.textView.textContainerInset
        let width = max(1, composition.textView.bounds.width - inset.left - inset.right)
        let scale = composition.view.window?.screen.scale ?? UIScreen.main.scale
        return ReaderInlineImageLayout.fitting(base, maximumWidth: (width * scale).rounded() / scale, maximumHeight: nil) ?? base
    }

    func updateTextHeightForCurrentLayout() {
        if isPaginatedMode {
            _ = updatePaginatedTextHeight()
        } else {
            _ = updateScrollingTextHeight()
        }
    }

    func requestTextLayoutRefresh() {
        needsTextLayoutRefresh = true
        composition.view.setNeedsLayout()
    }

    func layoutCommittedViewport() {
        if let pdf = composition.contentSurface.pdfPresentation {
            composition.pageOverflowGuard.isHidden = true
            composition.pageUnderflowGuard.isHidden = true
            pdf.refreshPosition()
            return
        }
        applyReaderMargins()
        // The parent callback can precede UIScrollView's child layout. Apply
        // the final text width before measuring page geometry.
        composition.scrollView.layoutIfNeeded()
        preparedPresentation.presentPreparedProjectionDuringCommittedLayoutIfReady()
        fitInlineImagesToTextViewport()
        if isPaginatedMode {
            let viewportSize = composition.scrollView.bounds.size
            if viewportSize.width > 0, viewportSize.height > 0,
               (needsTextLayoutRefresh || viewportSize != lastPaginatedViewportSize) {
                if updatePaginatedTextHeight() {
                    lastPaginatedViewportSize = viewportSize
                    needsTextLayoutRefresh = false
                    observeOpenStage("reader_viewport_text_layout_committed")
                }
            }
            updatePageIndicator()
            updatePageOverflowGuard()
            diagnostics.updatePaginationProbe(layoutResult: paginatedLayoutResult, pageOffsets: paginatedPageOffsets, chromeHidden: chromeHidden)
        } else {
            composition.pageOverflowGuard.isHidden = true
            composition.pageUnderflowGuard.isHidden = true
            let viewportSize = composition.scrollView.bounds.size
            if viewportSize.width > 0, viewportSize.height > 0,
               (needsTextLayoutRefresh || viewportSize != lastScrollingViewportSize) {
                if updateScrollingTextHeight() {
                    lastScrollingViewportSize = viewportSize
                    needsTextLayoutRefresh = false
                    observeOpenStage("reader_viewport_text_layout_committed")
                }
            }
        }
        // Measurement changes the text height constraint. Commit that height
        // before restoring progress or publishing reader readiness.
        composition.scrollView.layoutIfNeeded()
        readingPosition.restorePendingViewportAnchorIfNeeded()
        preparedPresentation.finishPreparedProjectionLayoutIfNeeded()
        completeLoading()
        observeOpenStage("reader_view_did_layout_completed")
    }

}

private extension Array {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
