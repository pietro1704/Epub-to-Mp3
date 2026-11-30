#if os(macOS)
import AppKit
import Combine
import PDFKit

/// Translates PDFKit's visible or clicked text to the Rust narration axis.
@MainActor
final class MacReaderPDFView: PDFView {
    /// "Paginated" shows one page at a time, as on iOS; the page being read stays.
    func applyLayout(_ layout: ReaderLayout) {
        let mode: PDFDisplayMode = layout == .paginated ? .singlePage : .singlePageContinuous
        guard displayMode != mode else { return }
        let page = currentPage
        displayMode = mode
        autoScales = true
        layoutDocumentView()
        if let page { go(to: page) }
    }

    var audioMap: PDFReadingAudioMap?
    var onPlayFrom: ((PDFReadingAudioMap.Anchor) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let click = NSClickGestureRecognizer(target: self, action: #selector(showPlaybackMenu(_:)))
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The pages to show. Their narration map is built afterwards by `narrationMap(of:)`.
    nonisolated static func prepare(_ url: URL) -> (document: PDFDocument?, wasNormalized: Bool, hasText: Bool) {
        guard let document = PDFDocument(url: url) else { return (nil, false, false) }
        let hasText = (0..<document.pageCount).contains {
            document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        // The scanned-spread path must not replace selectable source text.
        if !hasText, let normalized = PdfReadingPageNormalizer.normalizedDocument(from: url) {
            return (normalized, true, false)
        }
        // A scan has no text layer; OCR text read earlier is what Rust narrates.
        return (document, false, hasText || !PdfOcrPreparer.storedText(url).isEmpty)
    }

    nonisolated static func narrationMap(of url: URL) -> PDFReadingAudioMap? { PDFReadingAudioMap.read(url) }

    var isMappingNarration = false
    /// A Listen asked for while the map was being built.
    var pendingListen: (() -> Void)?

    func finishMappingNarration(_ map: PDFReadingAudioMap?) {
        audioMap = map
        isMappingNarration = false
        publishVisiblePosition()
        let listen = pendingListen
        pendingListen = nil
        listen?()
    }

    private var positionObservers: Set<AnyCancellable> = []
    /// Where the open book's visible position is published for playback (as `ReaderPDFPresentation` does on iOS).
    private var publication: (bookID: String, location: ReaderLocation)?

    /// Reopens the saved position, then saves every later move. Call once, after the document is laid out:
    /// PDFKit's moves while opening must not replace the saved position.
    func keepPosition(bookID: String, location: ReaderLocation) {
        positionObservers.removeAll()
        publication = (bookID, location)
        let defaults = location.defaults
        if let saved = ReaderProgressStore.savedPDFPosition(bookId: bookID, defaults: defaults),
           let page = document?.page(at: saved.page) {
            go(to: PDFDestination(page: page, at: CGPoint(x: saved.x, y: saved.y)))
        }
        var names = [Notification.Name.PDFViewPageChanged, .PDFViewVisiblePagesChanged]
            .map { NotificationCenter.default.publisher(for: $0, object: self) }
        // Scrolling within a page posts no PDFView notification.
        if let clip = documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            names.append(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: clip))
        }
        Publishers.MergeMany(names).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.publishVisiblePosition()
                self?.savePosition(bookID: bookID, defaults: defaults)
            }
        }.store(in: &positionObservers)
        publishVisiblePosition()
    }

    /// Without a published reader chapter, a new listening has no reader to highlight or follow.
    private func publishVisiblePosition() {
        guard let document, let page = currentPage else { return }
        let viewport = convert(visibleRect, to: page).intersection(page.bounds(for: displayBox))
        let character = viewport.isEmpty ? 0 : firstCharacter(in: page.selection(for: viewport), on: page) ?? 0
        publish(audioMap?.playbackAnchor(page: document.index(for: page), character: character))
    }

    private func publish(_ anchor: PDFReadingAudioMap.Anchor?) {
        guard let anchor, let publication, publication.location.readingBookID == publication.bookID else { return }
        publication.location.readerChapter = anchor.chapterIndex
        publication.location.pageRatio = anchor.ratio
    }

    private func savePosition(bookID: String, defaults: UserDefaults) {
        guard window != nil, let document, let page = currentPage else { return }
        let index = document.index(for: page)
        // The reader chrome covers the top inset; a destination lands below it.
        var readable = bounds
        let covered = documentView?.enclosingScrollView?.contentInsets.top ?? 0
        readable.size.height = max(1, readable.height - covered)
        if isFlipped { readable.origin.y += covered }
        let visible = convert(readable, to: page)
        let box = page.bounds(for: displayBox)
        let x = min(max(visible.minX, box.minX), box.maxX)
        let y = min(max(visible.maxY, box.minY), box.maxY)
        guard index != NSNotFound, x.isFinite, y.isFinite else { return }
        ReaderProgressStore.savePDFPosition(.init(page: index, x: Double(x), y: Double(y)),
                                            bookId: bookID, defaults: defaults)
    }

    @discardableResult
    func playFromVisiblePosition() -> Bool {
        guard let document, let page = currentPage, let audioMap, let onPlayFrom else { return false }
        let viewport = convert(visibleRect, to: page).intersection(page.bounds(for: displayBox))
        guard !viewport.isEmpty else { return false }
        let character = firstCharacter(in: page.selection(for: viewport), on: page) ?? 0
        guard let anchor = audioMap.playbackAnchor(page: document.index(for: page), character: character) else { return false }
        play(from: anchor, using: onPlayFrom)
        return true
    }

    /// The narration chapter of the first text visible on the current page.
    var currentChapter: Int? {
        guard let document, let page = currentPage, let audioMap else { return nil }
        let viewport = convert(visibleRect, to: page).intersection(page.bounds(for: displayBox))
        let character = viewport.isEmpty ? 0 : firstCharacter(in: page.selection(for: viewport), on: page) ?? 0
        let index = document.index(for: page)
        // A page whose text does not match the narration still belongs to the last chapter begun by then.
        return audioMap.anchor(page: index, character: character)?.chapterIndex
            ?? audioMap.chapters.lastIndex { $0.startPage.map { $0 <= index } ?? false }
    }

    func goToChapter(_ chapter: Int) {
        guard let chapters = audioMap?.chapters, chapters.indices.contains(chapter),
              let index = chapters[chapter].startPage, let page = document?.page(at: index) else { return }
        go(to: page)
    }

    private func firstCharacter(in selection: PDFSelection?, on page: PDFPage) -> Int? {
        guard let selection,
              selection.numberOfTextRanges(on: page) > 0 else { return nil }
        let location = selection.range(at: 0, on: page).location
        return location == NSNotFound ? nil : location
    }

    func playbackMenu(at point: NSPoint) -> NSMenu? {
        guard let document, let page = page(for: point, nearest: false) else { return nil }
        let pagePoint = convert(point, to: page)
        if let annotation = page.annotation(at: pagePoint),
           annotation.action != nil || annotation.type == PDFAnnotationSubtype.link.rawValue { return nil }
        guard let character = PDFReadingAudioMap.character(at: pagePoint, on: page),
              let anchor = audioMap?.anchor(page: document.index(for: page), character: character) else { return nil }

        let play = NSMenuItem(title: L10n.string("reader.selection.playFromHere"),
                              action: #selector(playFromMenu(_:)), keyEquivalent: "")
        play.target = self
        play.representedObject = anchor
        let menu = NSMenu()
        menu.addItem(play)
        return menu
    }

    @objc private func showPlaybackMenu(_ click: NSClickGestureRecognizer) {
        let point = click.location(in: self)
        playbackMenu(at: point)?.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func playFromMenu(_ item: NSMenuItem) {
        guard let anchor = item.representedObject as? PDFReadingAudioMap.Anchor else { return }
        if let onPlayFrom { play(from: anchor, using: onPlayFrom) }
    }

    private var toldSkippedPages = false

    /// Starts playback, then says once per opened book what the narration leaves out.
    private func play(from anchor: PDFReadingAudioMap.Anchor, using start: (PDFReadingAudioMap.Anchor) -> Void) {
        publish(anchor)
        start(anchor)
        guard !toldSkippedPages, let notice = audioMap?.skippedPagesNotice, let window else { return }
        toldSkippedPages = true
        let alert = NSAlert()
        alert.messageText = notice
        alert.addButton(withTitle: L10n.string("common.ok"))
        alert.beginSheetModal(for: window)
    }
}
#endif
