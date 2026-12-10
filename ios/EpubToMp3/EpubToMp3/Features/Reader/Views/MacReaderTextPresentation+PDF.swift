#if os(macOS)
import AppKit
import PDFKit

extension MacReaderTextPresentation {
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
