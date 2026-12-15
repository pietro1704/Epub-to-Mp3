import PDFKit

/// Position and narration readiness of one open PDF, shared by the Mac and iOS readers. Each reader keeps only
/// its geometry (which part of the view is readable) and its alerts.
@MainActor
final class ReaderPDFSession {
    private(set) var audioMap: PDFReadingAudioMap?
    private(set) var isMappingNarration = false
    /// A Listen asked for while the map was being built.
    private var pendingListen: (() -> Void)?
    private var toldSkippedPages = false

    /// New pages are on screen; with `mapsNarration` their map follows in `finishMapping`.
    func begin(mapsNarration: Bool) {
        audioMap = nil
        isMappingNarration = mapsNarration
        pendingListen = nil
        toldSkippedPages = false
    }

    /// `publish` runs with the map in place, before any Listen that was waiting for it.
    func finishMapping(_ map: PDFReadingAudioMap?, publish: () -> Void) {
        audioMap = map
        isMappingNarration = false
        publish()
        let listen = pendingListen
        pendingListen = nil
        listen?()
    }

    func listen(_ action: @escaping () -> Void) {
        if isMappingNarration { pendingListen = action } else { action() }
    }

    /// What the narration leaves out, returned once per opened book. Ask only when it can be shown.
    func takeSkippedPagesNotice() -> String? {
        guard !toldSkippedPages, let notice = audioMap?.skippedPagesNotice else { return nil }
        toldSkippedPages = true
        return notice
    }

    /// The part of `rect` (view coordinates) that lies on `page`, in page coordinates.
    static func visibleArea(of page: PDFPage, in view: PDFView, rect: CGRect) -> CGRect {
        view.convert(rect, to: page).intersection(page.bounds(for: view.displayBox))
    }

    /// The first character selected by `area`, or the start of the page.
    static func firstCharacter(on page: PDFPage, in area: CGRect) -> Int {
        guard !area.isEmpty, let selection = page.selection(for: area),
              selection.numberOfTextRanges(on: page) > 0 else { return 0 }
        let location = selection.range(at: 0, on: page).location
        return location == NSNotFound ? 0 : location
    }

    /// Saves the top left corner of `rect` (the readable part of the view) as the place to reopen.
    static func savePosition(of page: PDFPage, in view: PDFView, rect: CGRect, bookID: String, defaults: UserDefaults) {
        guard let document = view.document else { return }
        let index = document.index(for: page)
        let visible = view.convert(rect, to: page)
        let box = page.bounds(for: view.displayBox)
        let x = min(max(visible.minX, box.minX), box.maxX)
        let y = min(max(visible.maxY, box.minY), box.maxY)
        guard index != NSNotFound, x.isFinite, y.isFinite else { return }
        ReaderProgressStore.savePDFPosition(.init(page: index, x: Double(x), y: Double(y)),
                                            bookId: bookID, defaults: defaults)
    }

    static func savedPosition(in document: PDFDocument, bookID: String,
                              defaults: UserDefaults) -> (page: PDFPage, point: CGPoint)? {
        guard let saved = ReaderProgressStore.savedPDFPosition(bookId: bookID, defaults: defaults),
              let page = document.page(at: saved.page) else { return nil }
        return (page, CGPoint(x: saved.x, y: saved.y))
    }

    /// Without a published reader chapter, a new listening has no reader to highlight or follow.
    static func publish(_ anchor: PDFReadingAudioMap.Anchor?, bookID: String, to location: ReaderLocation) {
        guard let anchor, location.readingBookID == bookID else { return }
        location.readerChapter = anchor.chapterIndex
        location.pageRatio = anchor.ratio
    }
}
