#if os(macOS)
import AppKit
import PDFKit
import Combine

/// Clips the sliding pages and lets every click reach the reader underneath.
private final class MacPageSlideView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Paints the page background itself, so cached page snapshots include it.
private final class MacReaderPageMaskView: NSView {
    var color = NSColor.clear {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.intersection(dirtyRect).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Owns Mac chapter mounting and saved-position restoration after committed layout.
@MainActor
final class MacReaderTextPresentation {
    private let location: ReaderLocation
    private let document: MacReaderDocument
    private let composition: MacReaderViewComposition
    private let settings: AppSettings
    private let preparedRenderer: PreparedChapterRenderer
    private let initialPositionScheduler: (@escaping @MainActor () -> Void) -> Void
    private let reducesMotion: () -> Bool
    private let repaintSavedHighlights: (Int) -> Void
    private let prepareChapterProjection: (String, Int) -> Void
    private let selectCurrentTOCRow: () -> Void
    private let closeReader: () -> Void
    /// A chapter shown from the same scroll offset moves no viewport, so it must be announced.
    var onChapterShown: () -> Void = {}
    private let observeOpenStage: (String) -> Void
    private var settingsCancellables: Set<AnyCancellable> = []
    private lazy var pageMask: MacReaderPageMaskView = {
        let mask = MacReaderPageMaskView(frame: .zero)
        mask.setAccessibilityIdentifier("reader.pageMask")
        return mask
    }()
    var onPlayPDF: ((PDFReadingAudioMap.Anchor) -> Void)?
    private var pageIndicator: NSTextField { composition.pageIndicator }
    private var textView: MacReaderTextView { composition.textView }
    private var contentScrollView: NSScrollView { composition.contentScrollView }
    private var toolbar: NSStackView { composition.toolbar }
    private var bookTitleLabel: NSTextField { composition.bookTitleLabel }
    private var chapterTitleLabel: NSTextField { composition.chapterTitleLabel }
    private var statusLabel: NSTextField { composition.statusLabel }
    private var view: NSView { composition.view }
    private var loadGeneration: UUID {
        get { document.loadGeneration }
        set { document.loadGeneration = newValue }
    }
    private var presentationGeneration: UUID {
        get { document.presentationGeneration }
        set { document.presentationGeneration = newValue }
    }
    private var activeBookOpenJourneyID: UUID? { document.openJourney.activeBookOpenJourneyID }
    private var fulltext: EbookFulltext? {
        get { document.fulltext }
        set { document.fulltext = newValue }
    }
    private var activePreparedChapter: PreparedReaderChapterStore.Snapshot? {
        get { document.activePreparedChapter }
        set { document.activePreparedChapter = newValue }
    }
    private var selectedChapter: Int {
        get { document.selectedChapter }
        set { document.selectedChapter = newValue }
    }
    private var currentBookId: String? {
        get { document.currentBookId }
        set { document.currentBookId = newValue }
    }
    private var hasRestoredInitialPosition: Bool {
        get { document.hasRestoredInitialPosition }
        set { document.hasRestoredInitialPosition = newValue }
    }
    private var isRestoringInitialPosition: Bool {
        get { document.isRestoringInitialPosition }
        set { document.isRestoringInitialPosition = newValue }
    }
    private var pendingAppearanceRefresh: Bool {
        get { document.pendingAppearanceRefresh }
        set { document.pendingAppearanceRefresh = newValue }
    }

    private let positionPolicy: ReadingPositionPolicy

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
    private lazy var continuous = MacReaderContinuousScroll(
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

    /// Call after the main text view was fitted again (resize, font or margin change).
    func continuousDidFit() {
        if isContinuousMode {
            continuous.refresh(activeHeight: textView.frame.height, textWidth: textView.bounds.width)
        }
    }

    private func continuousDidActivate(_ index: Int) {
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
    private func renderNeighbour(_ index: Int) -> NSAttributedString? {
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

    private func isActiveLoad(_ id: UUID, bookID: String) -> Bool { document.isActiveLoad(id, bookID: bookID) }

    func observeAppearance() {
        // Scrolling, page turns and window resizes all move or resize the viewport.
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
                guard let self else { return }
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
    private struct Passage {
        let chapter: Int
        let character: Int
        let offsetFromLine: CGFloat
        var restoredOffset: CGFloat
    }

    private var heldPassage: Passage?

    /// A font or margin change moves the text, so the reader follows the passage, not the offset. Until the person
    /// moves, successive changes keep the same passage; picking a new one each time would drift backwards.
    private func visiblePassage() -> Passage? {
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

    private func offset(showing passage: Passage, maximumY: CGFloat) -> CGFloat? {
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
            labels: [bookTitleLabel, chapterTitleLabel, statusLabel]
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

    private func chapter(at ordinal: Int) -> EbookFulltext.Chapter? { document.chapter(at: ordinal) }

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

    // MARK: - Page turn

    private weak var pageSlide: NSView?

    /// The page on screen, or nil when the turn must be instant. A turn that interrupts a slide ends it first.
    private func pageSlideSnapshot() -> NSImage? {
        pageSlide?.removeFromSuperview()
        guard settings.readerLayout == .paginated, settings.pageTurnStyle.onMac == .slide,
              !reducesMotion() else { return nil }
        return visiblePageImage()
    }

    private func visiblePageImage() -> NSImage? {
        let bounds = contentScrollView.bounds
        guard !bounds.isEmpty, let bitmap = contentScrollView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        contentScrollView.cacheDisplay(in: bounds, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    /// The destination is already committed; two pictures slide over it, so reading state never waits for motion.
    private func slidePage(from outgoing: NSImage?, forward: Bool) {
        guard let outgoing, let host = contentScrollView.superview else { return }
        contentScrollView.layoutSubtreeIfNeeded()
        guard let incoming = visiblePageImage() else { return }
        let overlay = MacPageSlideView(frame: contentScrollView.frame)
        overlay.layer?.backgroundColor = settings.readerColors.background.cgColor
        let travel = forward ? overlay.bounds.width : -overlay.bounds.width
        let old = NSImageView(frame: overlay.bounds)
        old.image = outgoing
        old.setAccessibilityIdentifier("reader.pageSlide.outgoing")
        let new = NSImageView(frame: overlay.bounds.offsetBy(dx: travel, dy: 0))
        new.image = incoming
        overlay.addSubview(old)
        overlay.addSubview(new)
        host.addSubview(overlay, positioned: .above, relativeTo: contentScrollView)
        pageSlide = overlay
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            old.animator().setFrameOrigin(NSPoint(x: -travel, y: 0))
            new.animator().setFrameOrigin(.zero)
        }, completionHandler: { [weak overlay] in
            MainActor.assumeIsolated { overlay?.removeFromSuperview() }
        })
    }

    // MARK: - Pagination (viewport snap) + progress restoration

    /// The line-aligned page starts of paginated one-column text, nil for every other surface.
    private func pageStarts() -> [CGFloat]? {
        guard settings.readerLayout == .paginated, contentScrollView.documentView === textView,
              !MacReaderTextLayout.showsColumns(textView) else { return nil }
        return MacReaderTextLayout.pageStarts(of: textView,
                                              viewportHeight: contentScrollView.contentView.bounds.height)
    }

    private func pageAligned(_ offset: CGFloat) -> CGFloat {
        guard let starts = pageStarts() else { return offset }
        return starts[MacReaderTextLayout.pageIndex(of: offset, in: starts)]
    }

    /// Covers the lines at the bottom of a page that belong to the next one. A free scroll shows everything.
    private func updatePageMask() {
        let bounds = contentScrollView.contentView.bounds
        guard let starts = pageStarts() else { pageMask.isHidden = true; return }
        let index = MacReaderTextLayout.pageIndex(of: bounds.origin.y, in: starts)
        guard abs(starts[index] - bounds.origin.y) <= 1, index + 1 < starts.count,
              starts[index + 1] < bounds.maxY else { pageMask.isHidden = true; return }
        if pageMask.superview !== textView { textView.addSubview(pageMask) }
        pageMask.color = settings.readerColors.background
        pageMask.frame = NSRect(x: 0, y: starts[index + 1], width: textView.frame.width,
                                height: bounds.maxY - starts[index + 1])
        pageMask.isHidden = false
    }

    /// Column pages are exact viewport pages; one column scrolls with an overlap.
    private static func pageStep(viewportHeight: CGFloat, columnar: Bool) -> CGFloat {
        max(1, viewportHeight * (columnar ? 1 : 0.9))
    }

    /// Numbers pages by the same step a page turn moves, ending where the text ends.
    func updatePageIndicator() {
        updatePageMask()
        guard !pageIndicator.isHidden, contentScrollView.documentView === textView,
              let container = textView.textContainer, let manager = textView.layoutManager else { return }
        let bounds = contentScrollView.contentView.bounds
        if let starts = pageStarts() {
            showPage(MacReaderTextLayout.pageIndex(of: bounds.origin.y, in: starts) + 1, of: starts.count)
            return
        }
        let columnar = MacReaderTextLayout.showsColumns(textView)
        let step = Self.pageStep(viewportHeight: bounds.height, columnar: columnar)
        var end = max(0, textView.frame.height - bounds.height)
        if !columnar {
            manager.ensureLayout(for: container)
            let textBottom = manager.usedRect(for: container).maxY + textView.textContainerOrigin.y
            end = min(end, max(0, textBottom - bounds.height))
        }
        let total = max(0, Int(((end - 1) / step).rounded(.up))) + 1
        let page = bounds.origin.y >= end - 1 ? total
            : min(total, max(1, Int((bounds.origin.y / step).rounded()) + 1))
        showPage(page, of: total)
    }

    private func showPage(_ page: Int, of total: Int) {
        let value = L10n.string("reader.pageOf", page, total)
        if pageIndicator.stringValue != value { pageIndicator.stringValue = value }
    }

    /// In `.paginated` mode, after a trackpad/scroll-wheel gesture ends,
    /// snaps the scroll position to the nearest page start so it lands on a
    /// "page" boundary. `.scrolling` mode is untouched (free continuous
    /// scroll).
    func handleScrollDidEndLiveScroll(_ notification: Notification) {
        guard settings.readerLayout == .paginated,
              let documentView = contentScrollView.documentView else { return }
        let clipView = contentScrollView.contentView
        let maxY = max(0, documentView.frame.height - clipView.bounds.height)
        let y = clipView.bounds.origin.y
        guard let snappedY = pageStarts()?.min(by: { abs($0 - y) < abs($1 - y) })
            ?? Self.pageSnapOffset(for: y, pageHeight: clipView.bounds.height, maximumOffset: maxY) else { return }
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: snappedY))
        contentScrollView.reflectScrolledClipView(clipView)
        persistReadingProgress()
    }

    /// Page starts are multiples of the viewport height plus the final page,
    /// which starts at the maximum offset so a chapter tail shorter than a
    /// full page stays reachable. Returns the page start nearest to `offset`.
    static func pageSnapOffset(for offset: CGFloat, pageHeight: CGFloat, maximumOffset: CGFloat) -> CGFloat? {
        guard pageHeight > 0 else { return nil }
        let maximum = max(0, maximumOffset)
        let clamped = min(max(offset, 0), maximum)
        let lower = min((clamped / pageHeight).rounded(.down) * pageHeight, maximum)
        let upper = min(lower + pageHeight, maximum)
        return clamped - lower < upper - clamped ? lower : upper
    }

    func persistReadingProgress() {
        guard activeBookOpenJourneyID == nil || (activePreparedChapter != nil && hasRestoredInitialPosition),
              !isRestoringInitialPosition,
              let bookId = currentBookId, let documentView = contentScrollView.documentView else { return }
        // Until the saved position is applied the reader only holds defaults (chapter 0, offset 0); writing them
        // back would replace where the user stopped. converter-core owns the rule.
        guard positionPolicy.shouldWrite(restoreResolved: hasRestoredInitialPosition, chapterIndex: selectedChapter,
                                         chapterCount: fulltext?.chapters.count) else { return }
        let clipView = contentScrollView.contentView
        let scrollable = max(documentView.frame.height - clipView.bounds.height, 1)
        let fraction = min(max(clipView.bounds.origin.y / scrollable, 0), 1)
        ReaderProgressStore.save(bookId: bookId, chapterIndex: selectedChapter, offsetFraction: fraction)
        if let chapter = chapter(at: selectedChapter) {
            var playbackFraction = clipView.bounds.origin.y / max(documentView.frame.height, 1)
            if let text = documentView as? NSTextView,
               text.string.utf16.count > 0 {
                if let visible = MacReaderTextLayout.characterRange(in: clipView.documentVisibleRect, of: text) {
                    playbackFraction = ReaderPageSourcePosition.ratio(renderedAt: visible.location,
                            in: text.string, source: chapter.text)
                        ?? Double(visible.location) / Double(text.string.utf16.count)
                }
            }
            ReaderPlaybackAnchor.publish(chapter: chapter, offsetFraction: playbackFraction, defaults: location.defaults)
        }
    }

    /// Called once, right after a fresh `loadCurrentBook()`, to jump back to
    /// the exact chapter + scroll fraction the user left off at. Runs on the
    /// next runloop tick so the scroll view has already been laid out.
    func restoreReadingProgressIfNeeded(bookId: String, completion: @escaping () -> Void) {
        let entry = hasRestoredInitialPosition ? nil : ReaderProgressStore.read(bookId: bookId)
        let generation = loadGeneration
        let presentation = presentationGeneration
        let chapterIndex = selectedChapter
        isRestoringInitialPosition = true
        initialPositionScheduler { [weak self] in
            guard let self, self.isActiveLoad(generation, bookID: bookId),
                  self.presentationGeneration == presentation else { return }
            if self.pendingAppearanceRefresh {
                self.pendingAppearanceRefresh = false
                self.applyCurrentReaderTheme()
                self.showChapter(self.selectedChapter)
            }
            self.view.layoutSubtreeIfNeeded()
            if self.contentScrollView.documentView === self.textView {
                MacReaderTextLayout.fit(self.textView, in: self.contentScrollView, columns: self.settings.readerColumns,
                                        paginated: self.settings.readerLayout == .paginated)
            }
            guard let documentView = self.contentScrollView.documentView else {
                self.isRestoringInitialPosition = false
                return
            }
            let clipView = self.contentScrollView.contentView
            let scrollable = max(documentView.frame.height - clipView.bounds.height, 0)
            // A navigation performed while layout was pending wins over
            // initial restoration; never move a newer chapter's viewport.
            if let entry, self.selectedChapter == chapterIndex {
                clipView.scroll(to: NSPoint(x: 0, y: self.pageAligned(entry.offsetFraction * scrollable)))
                self.contentScrollView.reflectScrolledClipView(clipView)
                self.updatePageIndicator()
                if let chapter = self.chapter(at: chapterIndex) {
                    ReaderPlaybackAnchor.publish(chapter: chapter, offsetFraction: entry.offsetFraction, defaults: self.location.defaults)
                }
            }
            self.isRestoringInitialPosition = false
            self.hasRestoredInitialPosition = true
            completion()
            if self.isActiveLoad(generation, bookID: bookId), self.selectedChapter != chapterIndex {
                self.persistReadingProgress()
            }
        }
    }

    var pdfChapterEstimates: [Int: TimeInterval] {
        (contentScrollView.documentView as? MacReaderPDFView)?.audioMap?.chapterEstimates ?? [:]
    }

    func playFromVisiblePDFPosition(presentUnavailable: @escaping () -> Void) -> Bool {
        guard let pdf = contentScrollView.documentView as? MacReaderPDFView else { return false }
        let listen = { [weak pdf] in
            if pdf?.playFromVisiblePosition() == false { presentUnavailable() }
        }
        if pdf.isMappingNarration { pdf.pendingListen = listen } else { listen() }
        return true
    }

    /// `onShown` runs once the pages are on screen; the call returns when listening is ready too.
    func showPDF(_ url: URL, onShown: (Bool) -> Void = { _ in }) async -> Bool? {
        let generation = loadGeneration
        let bookID = currentBookId
        let view = MacReaderPDFView(frame: contentScrollView.contentView.bounds)
        // PDFKit owns page scrolling; its outer surface fills the reader viewport.
        view.autoresizingMask = [.width, .height]
        view.autoScales = true
        view.applyLayout(settings.readerLayout)
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = true
        view.onPlayFrom = { [weak self, weak view] anchor in
            guard let self, let view, self.contentScrollView.documentView === view,
                  self.loadGeneration == generation, self.currentBookId == bookID else { return }
            self.onPlayPDF?(anchor)
        }
        composition.setPageIndicatorShown(false)
        statusLabel.stringValue = L10n.string("reader.pdf")
        chapterTitleLabel.stringValue = ""
        contentScrollView.documentView = view
        let prepared = await Task.detached(priority: .userInitiated) { MacReaderPDFView.prepare(url) }.value
        guard contentScrollView.documentView === view, loadGeneration == generation,
              currentBookId == bookID, !Task.isCancelled else { return nil }
        view.isMappingNarration = prepared.hasText
        view.document = prepared.document
        composition.protectPDFOpeningPosition(view)
        if let bookID { view.keepPosition(bookID: bookID, location: location) }
        onShown(prepared.wasNormalized)
        guard prepared.hasText else { return prepared.wasNormalized }
        let map = await Task.detached(priority: .userInitiated) { MacReaderPDFView.narrationMap(of: url) }.value
        guard contentScrollView.documentView === view, loadGeneration == generation,
              currentBookId == bookID, !Task.isCancelled else { return nil }
        view.finishMappingNarration(map)
        // A contents list opened meanwhile has no rows yet.
        composition.chaptersTable.reloadData()
        return prepared.wasNormalized
    }
}
#endif
