#if os(iOS)
import Combine
import PDFKit
import UIKit

@MainActor
final class ReaderPDFPresentation {
    let view: ReaderPDFView
    let bookID: String
    private let location: ReaderLocation
    private var defaults: UserDefaults { location.defaults }
    private weak var player: AudioPlayer?
    private var settings: AppSettings?
    private var observers: Set<AnyCancellable> = []
    private var scrollObservation: NSKeyValueObservation?
    private var highlight: PDFNarrationHighlight?
    private var hasLoaded = false
    private var searchTask: Task<Void, Never>?
    private var viewportPage: PDFPage?
    private var viewportOffset: CGPoint?
    private var viewportWidth: CGFloat = 0
    private var requestedLayout: ReaderLayout = .scrolling
    private var isViewportTransitioning = false
    /// Set while the reader moves itself, so its own page change is not taken for one the user made.
    private var isMovingItself = false
    /// The pages on screen after the last move that was accounted for.
    private var settledPages: [Int] = []
    private let narratedPlace = PDFNarratedPlace()
    private(set) var audioMap: PDFReadingAudioMap?
    private(set) var isMappingNarration = false
    /// Listen pressed while the narration map was pending; runs when the map arrives.
    private var pendingListen: (() -> Void)?
    var onToggleChrome: (() -> Void)?
    var onPlayFrom: ((PDFReadingAudioMap.Anchor) -> Void)?
    var onPositionChanged: ((PDFReadingAudioMap.Anchor?, Int, Int) -> Void)?

    init(view: ReaderPDFView, bookID: String, defaults: UserDefaults = .standard,
         settings: AppSettings? = nil, player: AudioPlayer? = nil) {
        self.view = view
        self.bookID = bookID
        self.location = ReaderLocation(defaults: defaults)
        self.settings = settings
        self.player = player
        view.autoScales = true
        view.onViewportResize = { [weak self] page in
            self?.configureDisplay(returningTo: page)
            self?.settleShownPages()
        }
        view.onReaderTap = { [weak self] point in self?.tap(at: point) }
        view.onReaderLongPress = { [weak self] point in self?.showActions(at: point) }
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewVisiblePagesChanged] {
            NotificationCenter.default.publisher(for: name, object: view).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.noteViewportMove()
                    self?.publishPosition()
                }
            }.store(in: &observers)
        }
        NotificationCenter.default.publisher(for: .PDFViewSelectionChanged, object: view).sink { [weak view] _ in
            MainActor.assumeIsolated { if view?.currentSelection != nil { view?.clearSelection() } }
        }.store(in: &observers)
        if let player {
            let highlight = PDFNarrationHighlight(player: player, settings: settings, surface: .init(
                bookID: { bookID }, pdfView: { [weak view] in view }, audioMap: { [weak self] in self?.audioMap }))
            highlight.observe()
            self.highlight = highlight
            player.playbackClock.audioOutput.$position
                .throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
                .sink { [weak self] _ in self?.refreshPairing() }.store(in: &observers)
            player.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshPairing() }.store(in: &observers)
        }
        applyLayout(settings?.readerLayout ?? .scrolling)
        startFollowingNarration()
    }

    func load(document: PDFDocument?, metadata: Data?) {
        show(document: document, mapsNarration: false)
        guard let document, let metadata else { return }
        finishMappingNarration(try? PDFReadingAudioMap(metadata: metadata,
            pageTexts: PDFReadingAudioMap.pageTexts(of: document)))
    }

    nonisolated static func narrationMap(of url: URL) -> PDFReadingAudioMap? {
#if DEBUG
        let started = Date()
        defer { lastNarrationMapSeconds = Date().timeIntervalSince(started) }
#endif
        return PDFReadingAudioMap.read(url)
    }

#if DEBUG
    /// Written by the read before its result is awaited; read only by the device measurement probe.
    nonisolated(unsafe) private static var lastNarrationMapSeconds: TimeInterval = 0
    private var narrationMapProbe: UILabel?

    /// In a launch with a generated long PDF, shows how long its narration map took to read.
    private func publishNarrationMapProbe(_ map: PDFReadingAudioMap?) {
        guard UITestGeneratedPDF.requestedPages(arguments: ProcessInfo.processInfo.arguments,
                                               isolated: AppIsolation.isActive) != nil else { return }
        narrationMapProbe?.removeFromSuperview()
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 280, height: 14))
        label.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        label.accessibilityIdentifier = "reader.pdf.narrationMapProbe"
        label.text = String(format: "mappedPages=%d seconds=%.2f", map?.pages.count ?? 0, Self.lastNarrationMapSeconds)
        view.superview?.addSubview(label)
        narrationMapProbe = label
    }
#endif

    /// Shows the pages and restores the saved position. With `mapsNarration`, the caller owes a
    /// `finishMappingNarration` call.
    func show(document: PDFDocument?, mapsNarration: Bool) {
        hasLoaded = false
        audioMap = nil
        isMappingNarration = mapsNarration
        pendingListen = nil
        highlight?.forget()
        narratedPlace.forget()
        toldSkippedPages = false
        view.document = document
        if let document, let saved = ReaderProgressStore.savedPDFPosition(bookId: bookID, defaults: defaults),
           let page = document.page(at: saved.page) {
            view.layoutIfNeeded()
            if view.isUsingPageViewController { view.go(to: page) }
            else { view.go(to: PDFDestination(page: page, at: CGPoint(x: saved.x, y: saved.y))) }
        }
        hasLoaded = true
        watchScrolling()
        settleShownPages()
        publishPosition()
    }

    func finishMappingNarration(_ map: PDFReadingAudioMap?) {
        isMappingNarration = false
        audioMap = map
#if DEBUG
        publishNarrationMapProbe(map)
#endif
        let names = ChapterNameStore.shared.names(bookID: bookID)
        for (index, chapter) in (map?.chapters ?? []).enumerated() {
            player?.updateReaderChapterTitle(chapter.title(names), for: index)
        }
        publishPosition()
        let listen = pendingListen
        pendingListen = nil
        listen?()
    }

    private var documentScrollView: UIScrollView? {
        var ancestor = view.documentView?.superview
        while let candidate = ancestor {
            if let scroll = candidate as? UIScrollView { return scroll }
            ancestor = candidate.superview
        }
        return nil
    }

    var documentOffset: CGPoint? { documentScrollView?.contentOffset }

    func prepareForViewportTransition() {
        guard !isViewportTransitioning else { return }
        isViewportTransitioning = true
        viewportPage = view.currentPage
        viewportOffset = documentOffset
        viewportWidth = view.bounds.width
    }

    func completeViewportTransition() {
        guard isViewportTransitioning else { return }
        view.layoutIfNeeded()
        // A raw offset only survives a height change: another width rescales the pages.
        if !view.isUsingPageViewController, view.bounds.width == viewportWidth,
           let viewportOffset, let scroll = documentScrollView {
            // PDFDestination restoration can align the bottom of a page with
            // the new viewport and advance currentPage. A chrome resize owns
            // geometry only, so preserve the document scroll view's raw origin.
            scroll.setContentOffset(viewportOffset, animated: false)
        } else if let viewportPage {
            view.go(to: viewportPage)
        }
        viewportPage = nil
        viewportOffset = nil
        settleShownPages()
        isViewportTransitioning = false
        publishPosition()
    }

    func applyLayout(_ mode: ReaderLayout) {
        requestedLayout = mode
        configureDisplay()
    }

    /// A page shown whole in a landscape viewport is unreadably small, so landscape
    /// always scrolls vertically at page width. Portrait restores the chosen layout.
    private func configureDisplay(returningTo resizedPage: PDFPage? = nil) {
        let isLandscape = view.bounds.width > view.bounds.height
        let mode: ReaderLayout = isLandscape ? .scrolling : requestedLayout
        let destination = resizedPage == nil ? view.currentDestination : nil
        let sourcePage = resizedPage ?? view.currentPage
        let targetMode: PDFDisplayMode = mode == .paginated ? .singlePage : .singlePageContinuous
        let direction: PDFDisplayDirection = mode == .paginated ? .horizontal : .vertical
        guard view.isUsingPageViewController != (mode == .paginated) || view.displayDirection != direction
            || (mode == .scrolling && view.displayMode != targetMode) else { return }
        let wasPaginated = view.isUsingPageViewController
        moveItself {
            view.usePageViewController(false, withViewOptions: nil)
            view.displayMode = targetMode
            view.displayDirection = direction
            view.usePageViewController(mode == .paginated, withViewOptions: nil)
            view.autoScales = true
            view.layoutIfNeeded()
            // A paginated page is shown whole, and restoring its destination in the
            // continuous layout can land on the next page: return to the page itself.
            if mode == .paginated || wasPaginated || resizedPage != nil, let sourcePage { view.go(to: sourcePage) }
            else if let destination { view.go(to: destination) }
        }
        watchScrolling()
        publishPosition()
    }

    var currentPage: Int? {
        guard let document = view.document, let page = view.currentPage else { return nil }
        let index = document.index(for: page)
        return index == NSNotFound ? nil : index
    }

    var currentAnchor: PDFReadingAudioMap.Anchor? {
        guard let page = view.currentPage, let index = currentPage else { return nil }
        let visible = view.convert(view.bounds, to: page).intersection(page.bounds(for: view.displayBox))
        guard !visible.isEmpty, let audioMap else { return nil }
        var character = 0
        if let selection = page.selection(for: visible), selection.numberOfTextRanges(on: page) > 0 {
            let location = selection.range(at: 0, on: page).location
            if location != NSNotFound { character = location }
        }
        return audioMap.anchor(page: index, character: character)
    }

    func anchor(at point: CGPoint, reach: [CGFloat] = [0, 6, 12]) -> PDFReadingAudioMap.Anchor? {
        guard let document = view.document, let page = view.page(for: point, nearest: false) else { return nil }
        guard let character = PDFReadingAudioMap.character(at: view.convert(point, to: page), on: page, reach: reach) else { return nil }
        return audioMap?.anchor(page: document.index(for: page), character: character)
    }

    func persistPosition() {
        guard hasLoaded, !isViewportTransitioning, let sourcePage = view.currentPage,
              let document = view.document else { return }
        let page = document.index(for: sourcePage)
        let visible = view.convert(view.bounds, to: sourcePage)
        let bounds = sourcePage.bounds(for: view.displayBox)
        let x = min(max(visible.minX, bounds.minX), bounds.maxX)
        let y = min(max(visible.maxY, bounds.minY), bounds.maxY)
        guard page != NSNotFound, x.isFinite, y.isFinite else { return }
        // currentDestination can describe a neighboring page in continuous
        // mode. Persist the page reported to the reader and a point in it.
        ReaderProgressStore.savePDFPosition(.init(page: page, x: Double(x), y: Double(y)), bookId: bookID, defaults: defaults)
    }

    func refreshPosition() { publishPosition() }

    deinit {
        searchTask?.cancel()
        // The reader is going away: it no longer shows anything, so the player must offer "Go to reading".
        let pairing = player?.readerPairing
        let owner = ObjectIdentifier(self)
        Task { @MainActor in pairing?.release(owner: owner) }
    }

    /// Publishes whether a visible page holds the narrated character (see ReaderNarrationPairing) and, while the
    /// narration is playing and has left the visible pages, follows it (READER-FOLLOW-NARRATION).
    private func refreshPairing() {
        guard let player else { return }
        let paired = computePaired(player)
        player.readerPairing.publish(paired: paired, owner: ObjectIdentifier(self))
        let place = spokenPlace(player)
        follower?.evaluate(paired: paired,
                           spokenPage: place.map { PDFNarratedLine($0, in: view)?.id ?? $0.page })
    }

    /// Scrolling inside one page posts no page change, so the user's own scroll is watched directly.
    private func watchScrolling() {
        scrollObservation = documentScrollView?.observe(\.contentOffset) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard scroll.isDragging || scroll.isDecelerating, let self, let player = self.player,
                      self.follower?.isSuspended == false, !self.computePaired(player) else { return }
                self.follower?.userTurnedThePage()
            }
        }
    }

    /// Any page change that the reader did not make itself came from the user (page turn, scroll, contents).
    /// PDFKit also posts these notifications when the same pages are laid out again (a resize, the player
    /// bar), which is not a page turn. It may post a late one for the reader's own move: landing on the
    /// narrated page is never a reason to stop following, so a paired page is ignored.
    private func noteViewportMove() {
        guard hasLoaded, !isViewportTransitioning, !isMovingItself, !view.isLayingOutResize else { return }
        let pages = shownPages
        guard pages != settledPages else { return }
        settledPages = pages
        guard let player, !computePaired(player) else { return }
        follower?.userTurnedThePage()
    }

    /// The current page, then every visible page.
    private var shownPages: [Int] {
        guard let document = view.document else { return [] }
        return ([view.currentPage].compactMap { $0 } + view.visiblePages)
            .map { document.index(for: $0) }.filter { $0 != NSNotFound }
    }

    private func moveItself(_ move: () -> Void) {
        isMovingItself = true
        move()
        isMovingItself = false
        settleShownPages()
    }

    private func settleShownPages() { settledPages = shownPages }

    var currentPageNumber: Int? { currentPage.map { $0 + 1 } }

    func pageNumber(of playback: ReaderPlaybackLocation) -> Int? {
        let index = playback.chapterIndex
        guard let map = audioMap, map.chapters.indices.contains(index) else { return nil }
        let text = map.chapters[index].text
        let offset = playback.characterOffset(chapterText: text, renderedText: text)
        return map.displayLocation(chapter: index, character: offset).map { $0.page + 1 }
    }

    private var follower: ReaderNarrationFollower?
    var onFollowPauseChanged: (() -> Void)?
    var isFollowPaused: Bool { follower?.isSuspended == true }

    /// Starts following the narration of `bookID`; the reader owns the lifetime of the player subscription.
    private func startFollowingNarration() {
        guard follower == nil, let player else { return }
        let follower = ReaderNarrationFollower(player: player, bookID: bookID) { [weak self] location in
            guard self?.settings?.readerAutoScroll != false else { return }
            self?.revealPlaybackLocation(location)
        }
        follower.start { [weak self] in
            self?.narratedPlace.forget()
            self?.refreshPairing()
        }
        follower.onSuspensionChange = { [weak self] in self?.onFollowPauseChanged?() }
        self.follower = follower
    }

    private func spokenPlace(_ player: AudioPlayer) -> PDFNarratedPlace.Place? {
        guard hasLoaded, player.isPlaybackForReaderBook(bookID), let map = audioMap else { return nil }
        return narratedPlace.resolve(player: player, map: map)
    }

    private func computePaired(_ player: AudioPlayer) -> Bool {
        guard let spoken = spokenPlace(player), let document = view.document else { return false }
        var visible = view.visiblePages.map { document.index(for: $0) }.filter { $0 != NSNotFound }
        if let current = currentPage { visible.append(current) }
        return ReaderNarrationPairing.isPaired(spokenPage: spoken.page, visiblePages: visible)
            && PDFNarratedLine(spoken, in: view)?.isOnScreen != false
    }

    private func publishPosition() {
        guard hasLoaded, !isViewportTransitioning, let index = currentPage, let document = view.document else { return }
        refreshPairing()
        persistPosition()
        view.accessibilityValue = L10n.string("reader.pageOf", index + 1, document.pageCount)
        let anchor = currentAnchor
        if let anchor, location.readingBookID == bookID {
            location.readerChapter = anchor.chapterIndex
            location.pageRatio = anchor.ratio
        }
        onPositionChanged?(anchor, index + 1, document.pageCount)
    }

    func turnPage(forward: Bool) {
        if forward, view.canGoToNextPage { view.goToNextPage(nil) }
        else if !forward, view.canGoToPreviousPage { view.goToPreviousPage(nil) }
    }

    private func tap(at point: CGPoint) {
        if let page = view.page(for: point, nearest: false),
           let annotation = page.annotation(at: view.convert(point, to: page)),
           annotation.action != nil || annotation.type == PDFAnnotationSubtype.link.rawValue {
            return // Let PDFKit handle document links.
        }
        if let anchor = anchor(at: point, reach: [0]) {
            presentPlaybackActions(at: point, anchor: anchor)
            return
        }
        switch ReaderTapAction.resolve(point: point, in: view.bounds, isPaginated: settings?.readerLayout == .paginated) {
        case .toggleChrome: onToggleChrome?()
        case .turnPage(let forward): turnPage(forward: forward)
        case .scrollScreen: break // PDF has no scrolling fallback; edge taps only exist in paginated mode
        case .none: break
        }
    }

    func playFromCurrentPosition() {
        if isMappingNarration {
            pendingListen = { [weak self] in self?.playFromCurrentPosition() }
            return
        }
        // A textless current page has no anchor of its own; narration starts at the next page with text.
        guard let anchor = currentAnchor ?? currentPage.flatMap({ audioMap?.playbackAnchor(page: $0) }) else {
            showUnavailable(); return
        }
        play(from: anchor)
    }

    private var toldSkippedPages = false

    /// Starts playback, then says once per opened book what the narration leaves out.
    private func play(from anchor: PDFReadingAudioMap.Anchor) {
        onPlayFrom?(anchor)
        guard !toldSkippedPages, let notice = audioMap?.skippedPagesNotice,
              let controller = presenter(), controller.presentedViewController == nil else { return }
        toldSkippedPages = true
        let alert = UIAlertController(title: nil, message: notice, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default))
        controller.present(alert, animated: true)
    }

    private func showActions(at point: CGPoint) {
        guard !isMappingNarration else { return } // "Audio unavailable" would be false while the map is pending.
        presentPlaybackActions(at: point, anchor: anchor(at: point))
    }

    private func presentPlaybackActions(at point: CGPoint, anchor: PDFReadingAudioMap.Anchor?) {
        guard let controller = presenter(), controller.presentedViewController == nil else { return }
        let alert = UIAlertController(title: L10n.string("reader.selection.playFromHere"), message: nil, preferredStyle: .actionSheet)
        let play = UIAlertAction(title: L10n.string("reader.selection.playFromHere"), style: .default) { [weak self] _ in
            // The action sheet is still presented while its handler runs.
            if let anchor { DispatchQueue.main.async { self?.play(from: anchor) } }
        }
        play.isEnabled = anchor != nil
        alert.addAction(play)
        if anchor == nil { alert.message = L10n.string("reader.pdf.audioUnavailable") }
        alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = view
        alert.popoverPresentationController?.sourceRect = CGRect(origin: point, size: CGSize(width: 1, height: 1))
        // Outside taps dismiss the action instead of reaching the PDF reader.
        alert.popoverPresentationController?.passthroughViews = []
        controller.present(alert, animated: true)
    }

    private func showUnavailable() {
        guard let controller = presenter(), controller.presentedViewController == nil else { return }
        let alert = UIAlertController(title: L10n.string("reader.selection.playFromHere"),
            message: L10n.string("reader.pdf.audioUnavailable"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default))
        controller.present(alert, animated: true)
    }

    func goToChapter(_ chapter: Int) {
        guard let map = audioMap, map.chapters.indices.contains(chapter),
              let index = map.chapters[chapter].startPage, let page = view.document?.page(at: index) else { return }
        view.go(to: page)
        publishPosition()
    }

    func revealPlaybackLocation(_ location: ReaderPlaybackLocation) {
        let isFollowing = follower?.isRevealing == true
        if !isFollowing { follower?.userAskedToGoToReading() }
        let index = location.chapterIndex
        guard let map = audioMap, map.chapters.indices.contains(index) else { return }
        let text = map.chapters[index].text
        let confirmed = location.confirmedCharacterOffset(chapterText: text, renderedText: text)
        let narrated = player.flatMap { $0.isPlaybackForReaderBook(bookID) ? narratedPlace.resolve(player: $0, map: map) : nil }
        let match: PDFNarratedPlace.Place?
        if isFollowing {
            // Following goes to the page pairing is judged by, and waits while a streamed listening has not
            // reported where it is: the chapter clock would name a page near the start of the chapter.
            if narrated == nil, !location.playsWholeChapterFile { return }
            match = narrated
        } else if let confirmed {
            match = map.displayLocation(chapter: index, character: confirmed)
        } else {
            // "Go to reading" always goes somewhere: the last heard place or, failing that, the clock's estimate.
            match = narrated ?? map.displayLocation(chapter: index,
                character: location.characterOffset(chapterText: text, renderedText: text))
        }
        guard let match, let page = view.document?.page(at: match.page) else {
            moveItself { goToChapter(index) }
            return
        }
        moveItself {
            if let line = PDFNarratedLine(match, in: view) {
                view.go(to: line.destination)
            } else {
                view.go(to: page)
            }
        }
        publishPosition()
    }

    func promptSearch() {
        guard let controller = presenter(), controller.presentedViewController == nil else { return }
        let alert = UIAlertController(title: L10n.string("reader.search.placeholder"), message: nil, preferredStyle: .alert)
        alert.addTextField()
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default) { [weak self, weak alert] _ in
            guard let self, let query = alert?.textFields?.first?.text, !query.isEmpty else { return }
            search(query)
        })
        alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
        controller.present(alert, animated: true)
    }

    private func search(_ query: String) {
        searchTask?.cancel()
        guard let document = view.document else { return }
        searchTask = Task { [weak self] in
            let hit = await ReaderPDFSearch.firstHit(query: query, in: document)
            guard let self, !Task.isCancelled, view.document === document, let hit else { return }
            if let result = hit.selection {
                view.go(to: result)
                result.color = .systemYellow
                if let highlight { highlight.showSearchResult(result) }
                else { view.highlightedSelections = [result] }
            } else {
                view.go(to: hit.page)
                if let range = hit.recognized { highlight?.showSearchResult(range, on: hit.page) }
            }
            publishPosition()
        }
    }

    private func presenter() -> UIViewController? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller }
            responder = next
        }
        return nil
    }
}
#endif
