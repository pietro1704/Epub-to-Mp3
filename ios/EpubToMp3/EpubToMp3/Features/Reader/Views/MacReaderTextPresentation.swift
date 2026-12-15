#if os(macOS)
import AppKit
import PDFKit
import Combine

/// Owns Mac chapter mounting and saved-position restoration after committed layout.
@MainActor
final class MacReaderTextPresentation {
    let location: ReaderLocation
    let document: MacReaderDocument
    let composition: MacReaderViewComposition
    let settings: AppSettings
    let preparedRenderer: PreparedChapterRenderer
    let initialPositionScheduler: (@escaping @MainActor () -> Void) -> Void
    let reducesMotion: () -> Bool
    let repaintSavedHighlights: (Int) -> Void
    let prepareChapterProjection: (String, Int) -> Void
    let selectCurrentTOCRow: () -> Void
    let closeReader: () -> Void
    /// A chapter shown from the same scroll offset moves no viewport, so it must be announced.
    var onChapterShown: () -> Void = {}
    let observeOpenStage: (String) -> Void
    var settingsCancellables: Set<AnyCancellable> = []
    lazy var pageMask: MacReaderPageMaskView = {
        let mask = MacReaderPageMaskView(frame: .zero)
        mask.setAccessibilityIdentifier("reader.pageMask")
        return mask
    }()
    weak var pageSlide: NSView?
    var pageSwipe: MacPageSwipe?
    var swallowsMomentum = false
    /// Sideways travel of the current whole-book-scroll swipe; nil between gestures.
    var chapterSwipeTravel: CGFloat?
    var onPlayPDF: ((PDFReadingAudioMap.Anchor) -> Void)?
    var pageIndicator: NSTextField { composition.pageIndicator }
    var textView: MacReaderTextView { composition.textView }
    var contentScrollView: NSScrollView { composition.contentScrollView }
    var toolbar: NSStackView { composition.toolbar }
    var bookTitleLabel: NSTextField { composition.bookTitleLabel }
    var chapterTitleLabel: NSTextField { composition.chapterTitleLabel }
    var statusLabel: NSTextField { composition.statusLabel }
    var view: NSView { composition.view }
    var loadGeneration: UUID {
        get { document.loadGeneration }
        set { document.loadGeneration = newValue }
    }
    var presentationGeneration: UUID {
        get { document.presentationGeneration }
        set { document.presentationGeneration = newValue }
    }
    var activeBookOpenJourneyID: UUID? { document.openJourney.activeBookOpenJourneyID }
    var fulltext: EbookFulltext? {
        get { document.fulltext }
        set { document.fulltext = newValue }
    }
    var activePreparedChapter: PreparedReaderChapterStore.Snapshot? {
        get { document.activePreparedChapter }
        set { document.activePreparedChapter = newValue }
    }
    var selectedChapter: Int {
        get { document.selectedChapter }
        set { document.selectedChapter = newValue }
    }
    var currentBookId: String? {
        get { document.currentBookId }
        set { document.currentBookId = newValue }
    }
    var hasRestoredInitialPosition: Bool {
        get { document.hasRestoredInitialPosition }
        set { document.hasRestoredInitialPosition = newValue }
    }
    var isRestoringInitialPosition: Bool {
        get { document.isRestoringInitialPosition }
        set { document.isRestoringInitialPosition = newValue }
    }
    var pendingAppearanceRefresh: Bool {
        get { document.pendingAppearanceRefresh }
        set { document.pendingAppearanceRefresh = newValue }
    }

    let positionPolicy: ReadingPositionPolicy

    init(document: MacReaderDocument, composition: MacReaderViewComposition, settings: AppSettings, location: ReaderLocation,
         renderer: PreparedChapterRenderer,
         initialPositionScheduler: @escaping (@escaping @MainActor () -> Void) -> Void,
         stageObserver: (@Sendable (String, UInt64) -> Void)?, reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         repaintSavedHighlights: @escaping (Int) -> Void,
         prepareChapterProjection: @escaping (String, Int) -> Void, selectCurrentTOCRow: @escaping () -> Void,
         positionPolicy: ReadingPositionPolicy = ReadingPositionPolicy(),
         closeReader: @escaping () -> Void) {
        self.positionPolicy = positionPolicy
        self.location = location
        self.document = document
        self.composition = composition
        self.settings = settings
        preparedRenderer = renderer
        self.initialPositionScheduler = initialPositionScheduler
        self.reducesMotion = reducesMotion
        self.repaintSavedHighlights = repaintSavedHighlights
        self.prepareChapterProjection = prepareChapterProjection
        self.selectCurrentTOCRow = selectCurrentTOCRow
        self.closeReader = closeReader
        observeOpenStage = { stageObserver?($0, DispatchTime.now().uptimeNanoseconds) }
    }

    /// Whole-book scrolling: neighbouring chapters mounted around the active one.
    lazy var continuous = MacReaderContinuousScroll(
        scrollView: composition.contentScrollView,
        textView: composition.textView,
        chapterCount: { [weak self] in self?.document.fulltext?.chapters.count ?? 0 },
        render: { [weak self] in self?.renderNeighbour($0) },
        activated: { [weak self] in self?.continuousDidActivate($0) }
    )

    var isContinuousMode: Bool {
        settings.readerLayout.scrollsAcrossChapters && fulltext != nil && settings.readerColumns == 1
            && contentScrollView.documentView === textView
    }
    var mountedContinuousChapters: [Int] { continuous.mountedChapters }

    func neighbourSpokenLineIsVisible(chapter: Int, characterOffset: (String) -> Int) -> Bool? {
        isContinuousMode ? continuous.neighbourSpokenLineIsVisible(chapter: chapter, characterOffset: characterOffset) : nil
    }

    /// Call after the main text view was fitted again (resize, font or margin change).
    func continuousDidFit() {
        if isContinuousMode {
            continuous.refresh(activeHeight: textView.frame.height, textWidth: textView.bounds.width)
        }
    }

    func continuousDidActivate(_ index: Int) {
        guard let chapter = chapter(at: index) else { return }
        selectedChapter = index
        heldPassage = nil
        chapterTitleLabel.stringValue = chapter.name ?? ""
        MacReaderTextLayout.fit(textView, in: contentScrollView, columns: settings.readerColumns, paginated: false)
        repaintSavedHighlights(index)
        composition.setFootnotesAvailable(chapter.footnotes?.isEmpty == false)
        ReaderPlaybackAnchor.publish(chapter: chapter, offsetFraction: 0, defaults: location.defaults)
        if let bookID = currentBookId { prepareChapterProjection(bookID, index) }
        selectCurrentTOCRow()
        continuous.refresh(activeHeight: textView.frame.height, textWidth: textView.bounds.width)
        onChapterShown()
    }

    /// A neighbour is rendered exactly like the active chapter.
    func renderNeighbour(_ index: Int) -> NSAttributedString? {
        guard let chapter = chapter(at: index), let bookID = currentBookId else { return nil }
        if let rendered = preparedRenderer.render(
            bookID: bookID, chapterIndex: index, chapter: chapter,
            textSettings: ReaderTextSettings(settings: settings), fontDirectoryURL: document.fontDirectoryURL) {
            return NSAttributedString(attributedString: rendered)
        }
        return NSAttributedString(string: chapter.text, attributes: [
            .font: ReaderFontCatalog.font(for: settings.readerOverrideFontFamily ? settings.readerFontFamily : .original,
                                          size: settings.readerPointSize),
            .foregroundColor: settings.readerColors.foreground,
        ])
    }

    func isActiveLoad(_ id: UUID, bookID: String) -> Bool { document.isActiveLoad(id, bookID: bookID) }

    func observeAppearance() {
        // Scrolling, page turns and window resizes all move or resize the viewport.
        (contentScrollView as? MacReaderScrollView)?.onSwipe = { [weak self] dx, dy, phase, momentum in
            self?.swipePage(deltaX: dx, deltaY: dy, phase: phase, momentum: momentum) ?? false
        }
        contentScrollView.contentView.postsBoundsChangedNotifications = true
        contentScrollView.contentView.postsFrameChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        let moves: [(Notification.Name, NSView)] = [
            (NSView.boundsDidChangeNotification, contentScrollView.contentView),
            (NSView.frameDidChangeNotification, contentScrollView.contentView),
            (NSView.frameDidChangeNotification, textView),
        ]
        for (name, source) in moves {
            NotificationCenter.default.publisher(for: name, object: source)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.updatePageIndicator() }
                .store(in: &settingsCancellables)
        }
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.settings.isEditingAppearance else { return }
                if let pdf = self.contentScrollView.documentView as? MacReaderPDFView {
                    pdf.applyLayout(self.settings.readerLayout)
                    return
                }
                guard self.chapter(at: self.selectedChapter) != nil else { return }
                if self.isRestoringInitialPosition {
                    self.pendingAppearanceRefresh = true
                    return
                }
                // @Published emits before mutation. The queued delivery above
                // reads the committed settings and preserves the exact viewport
                // while regenerating authored colors when returning to light.
                let origin = self.contentScrollView.contentView.bounds.origin
                let passage = self.visiblePassage()
                self.applyCurrentReaderTheme()
                self.showChapter(self.selectedChapter)
                // A new column count can shorten the document.
                let maximumY = max(0, (self.contentScrollView.documentView?.frame.height ?? 0)
                    - self.contentScrollView.contentView.bounds.height)
                let target = passage.flatMap { self.offset(showing: $0, maximumY: maximumY) }
                    ?? self.pageAligned(min(origin.y, maximumY))
                self.contentScrollView.contentView.scroll(to: NSPoint(x: origin.x, y: target))
                self.heldPassage = passage.map {
                    var held = $0
                    held.restoredOffset = self.contentScrollView.contentView.bounds.origin.y
                    return held
                }
                self.contentScrollView.reflectScrolledClipView(self.contentScrollView.contentView)
                self.updatePageIndicator()
                self.persistReadingProgress()
            }
            .store(in: &settingsCancellables)
    }

    /// The first character on screen, and where the viewport sat relative to its line.
    struct Passage {
        let chapter: Int
        let character: Int
        let offsetFromLine: CGFloat
        var restoredOffset: CGFloat
    }

    var heldPassage: Passage?

    /// A font or margin change moves the text, so the reader follows the passage, not the offset. Until the person
    /// moves, successive changes keep the same passage; picking a new one each time would drift backwards.
    func visiblePassage() -> Passage? {
        let clipView = contentScrollView.contentView
        guard contentScrollView.documentView === textView else { return nil }
        let y = clipView.bounds.origin.y
        if let held = heldPassage, held.chapter == selectedChapter, abs(held.restoredOffset - y) <= 0.5 { return held }
        var area = clipView.documentVisibleRect
        // The line that ends exactly at the top edge belongs to the previous page.
        area.origin.y += 1
        area.size.height -= 1
        guard y > 0.5, let visible = MacReaderTextLayout.characterRange(in: area, of: textView) else { return nil }
        // Glyph bounds can overlap the next line, so AppKit may also report the line above the top edge.
        for character in visible.location..<NSMaxRange(visible) {
            guard let line = MacReaderTextLayout.lineRect(forCharacterAt: character, in: textView) else { return nil }
            if line.maxY > area.minY {
                return Passage(chapter: selectedChapter, character: character,
                               offsetFromLine: y - line.minY, restoredOffset: y)
            }
        }
        return nil
    }

    func offset(showing passage: Passage, maximumY: CGFloat) -> CGFloat? {
        guard contentScrollView.documentView === textView, let manager = textView.layoutManager else { return nil }
        // A line read before the whole text is laid out can still move.
        textView.textContainer.map { manager.ensureLayout(for: $0) }
        guard let line = MacReaderTextLayout.lineRect(forCharacterAt: passage.character, in: textView) else { return nil }
        let height = contentScrollView.contentView.bounds.height
        if settings.readerLayout == .paginated {
            if MacReaderTextLayout.showsColumns(textView), height > 0 {
                return min((line.minY / height).rounded(.down) * height, maximumY)
            }
            return min(pageAligned(line.minY), maximumY)
        }
        return min(max(0, line.minY + passage.offsetFromLine), maximumY)
    }

    func applyCurrentReaderTheme() {
        MacReaderTheme.apply(
            textSettings: ReaderTextSettings(settings: settings),
            surface: view,
            scrollView: contentScrollView,
            textView: textView,
            toolbar: toolbar,
            labels: [bookTitleLabel, chapterTitleLabel, statusLabel],
            headerFill: composition.headerFill
        )
    }

    func restoreSelectedChapter(bookID: String) async {
        guard let chapter = chapter(at: selectedChapter) else { return }
        observeOpenStage("selected_chapter_restore_started")
        _ = await preparedRenderer.restore(bookID: bookID, chapterIndex: selectedChapter,
                                           chapter: chapter, currentTextSettings: { ReaderTextSettings(settings: self.settings) },
                                           fontDirectoryURL: document.fontDirectoryURL)
        observeOpenStage("selected_chapter_restore_completed")
    }

    func showChapter(_ index: Int, scrollToEnd: Bool = false) {
        guard let chapter = chapter(at: index) else { return }
        // A mounted neighbour becomes the active chapter in place: no re-render and no visible jump.
        if isContinuousMode, !scrollToEnd, continuous.activateMounted(index) { return }
        presentationGeneration = UUID()
        chapterTitleLabel.stringValue = chapter.name ?? ""

        composition.setPageIndicatorShown(settings.readerLayout == .paginated && settings.readerShowPageNumbers)
        // Like the iPhone, pages have no scroll bar. Set before the text is measured: a bar can take width.
        contentScrollView.hasVerticalScroller = settings.readerLayout.isScrolling
        view.layoutSubtreeIfNeeded()
        pageIndicator.textColor = settings.readerColors.foreground

        contentScrollView.documentView = textView
        if let bookID = currentBookId,
           let rendered = preparedRenderer.render(
               bookID: bookID, chapterIndex: index, chapter: chapter,
               textSettings: ReaderTextSettings(settings: settings), fontDirectoryURL: document.fontDirectoryURL
           ) {
            textView.textStorage?.setAttributedString(NSAttributedString(attributedString: rendered))
        } else {
            textView.string = chapter.text
            textView.font = ReaderFontCatalog.font(for: settings.readerOverrideFontFamily ? settings.readerFontFamily : .original, size: settings.readerPointSize)
            textView.textColor = settings.readerColors.foreground
        }
        MacReaderTextLayout.fit(textView, in: contentScrollView, columns: settings.readerColumns,
                                paginated: settings.readerLayout == .paginated)
        repaintSavedHighlights(index)
        // NSTextView's responder actions need not move this read-only
        // viewport. Commit its measured destination directly.
        let clipView = contentScrollView.contentView
        let end = pageStarts()?.last ?? max(0, textView.frame.height - clipView.bounds.height)
        clipView.scroll(to: NSPoint(x: 0, y: scrollToEnd ? end : 0))
        contentScrollView.reflectScrolledClipView(clipView)
        if isContinuousMode {
            continuous.begin(active: index)
            continuous.refresh(activeHeight: textView.frame.height, textWidth: textView.bounds.width)
        } else {
            continuous.disable()
        }
        updatePageIndicator()
        composition.setFootnotesAvailable(chapter.footnotes?.isEmpty == false)
        ReaderPlaybackAnchor.publish(chapter: chapter, offsetFraction: 0, defaults: location.defaults)
        if let bookID = currentBookId { prepareChapterProjection(bookID, index) }
        onChapterShown()
    }

    func chapter(at ordinal: Int) -> EbookFulltext.Chapter? { document.chapter(at: ordinal) }

    func handleKeyboardEvent(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 124, 125, 49:
            scrollPage(forward: true)
            return true
        case 123, 126:
            scrollPage(forward: false)
            return true
        case 53:
            if !composition.dismissOpenPopover() { closeReader() }
            return true
        default:
            return false
        }
    }

    func scrollPage(forward: Bool) {
        guard activeBookOpenJourneyID == nil, !isRestoringInitialPosition else { return }
        guard let documentView = contentScrollView.documentView else { return }
        // PDFKit owns PDF paging: its view fills the outer viewport, so there is nothing here to scroll.
        if let pdf = documentView as? PDFView {
            if forward { pdf.goToNextPage(nil) } else { pdf.goToPreviousPage(nil) }
            return
        }
        contentScrollView.layoutSubtreeIfNeeded()
        let clipView = contentScrollView.contentView
        let visibleBounds = clipView.bounds
        // Whole-book scrolling: a page turn keeps going through the mounted neighbours; only at the end of the
        // mounted range does the chapter-by-chapter logic below take over.
        if isContinuousMode, continuous.mountedChapters.count > 1 {
            let insets = contentScrollView.contentInsets
            let step = Self.pageStep(viewportHeight: visibleBounds.height, columnar: false)
            let lowest = -insets.top
            let highest = max(0, documentView.frame.height - visibleBounds.height) + insets.bottom
            let target = min(max(visibleBounds.origin.y + (forward ? step : -step), lowest), highest)
            if abs(target - visibleBounds.origin.y) > 0.5 {
                clipView.scroll(to: NSPoint(x: visibleBounds.origin.x, y: target))
                contentScrollView.reflectScrolledClipView(clipView)
                continuous.settle()
                updatePageIndicator()
                persistReadingProgress()
                return
            }
        }
        let columnar = (documentView as? NSTextView).map(MacReaderTextLayout.showsColumns) ?? false
        let page = Self.pageStep(viewportHeight: visibleBounds.height, columnar: columnar)
        let maximumY = max(0, documentView.frame.height - visibleBounds.height)
        let atStart = visibleBounds.origin.y <= 1
        let starts = pageStarts()
        let atEnd: Bool
        if let last = starts?.last {
            atEnd = visibleBounds.origin.y >= last - 0.5
        } else if !columnar, let readerTextView = documentView as? NSTextView,
           let container = readerTextView.textContainer,
           let layoutManager = readerTextView.layoutManager {
            layoutManager.ensureLayout(for: container)
            let lastGlyphBottom = layoutManager.usedRect(for: container).maxY
            atEnd = clipView.documentVisibleRect.maxY >= lastGlyphBottom
        } else {
            atEnd = visibleBounds.origin.y >= maximumY - 1
        }
        if forward && atEnd, selectedChapter + 1 < (fulltext?.chapters.count ?? 0) {
            persistReadingProgress()
            let outgoing = pageSlideSnapshot()
            selectedChapter += 1
            showChapter(selectedChapter)
            slidePage(from: outgoing, forward: true)
            selectCurrentTOCRow()
            persistReadingProgress()
            return
        }
        if !forward && atStart, selectedChapter > 0 {
            persistReadingProgress()
            let outgoing = pageSlideSnapshot()
            selectedChapter -= 1
            showChapter(selectedChapter, scrollToEnd: true)
            slidePage(from: outgoing, forward: false)
            selectCurrentTOCRow()
            persistReadingProgress()
            return
        }
        let current = visibleBounds.origin.y
        let aligned = starts.map { starts in
            forward ? starts.first { $0 > current + 0.5 } ?? current : starts.last { $0 < current - 0.5 } ?? 0
        }
        let nextY = min(max(aligned ?? current + (forward ? page : -page), 0), maximumY)
        let outgoing = nextY == visibleBounds.origin.y ? nil : pageSlideSnapshot()
        clipView.scroll(to: NSPoint(x: visibleBounds.origin.x, y: nextY))
        contentScrollView.reflectScrolledClipView(clipView)
        updatePageMask()
        slidePage(from: outgoing, forward: forward)
        persistReadingProgress()
    }
}
#endif
