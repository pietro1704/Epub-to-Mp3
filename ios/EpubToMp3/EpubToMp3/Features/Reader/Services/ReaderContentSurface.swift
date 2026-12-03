#if os(iOS)
import PDFKit
import UIKit

/// Owns which native content surface is mounted in the reader.
///
/// TextKit layout, delegates, and reading interactions remain with the book
/// flow. This module only makes the mutually exclusive text and PDF
/// mounting rules explicit so an import can safely switch surfaces.
@MainActor
final class ReaderContentSurface {
    enum Kind: Equatable {
        case text
        case pdf
    }

    private let textView: UITextView
    private let readerView: UIView
    private let scrollView: UIScrollView
    private var pdfView: PDFView?
    private(set) var pdfPresentation: ReaderPDFPresentation?
    private var pdfContext: PDFContext?
    struct PDFContext {
        let bookID: String
        let settings: AppSettings
        let player: AudioPlayer
        let defaults: UserDefaults
        let toggleChrome: () -> Void
        let playFrom: (PDFReadingAudioMap.Anchor) -> Void
        let followPauseChanged: () -> Void
        let positionChanged: (PDFReadingAudioMap.Anchor?, Int, Int) -> Void
    }
    func configurePDF(_ context: PDFContext) { pdfContext = context }
    func applyPDFSettings(_ settings: AppSettings) { pdfPresentation?.applyLayout(settings.readerLayout) }

    private var pdfLoadingIndicator: UIActivityIndicatorView?
    private var pdfPreparationTask: Task<Void, Never>?
    private var pdfMountGeneration = 0

    private(set) var textLeadingConstraint: NSLayoutConstraint!
    private(set) var textTrailingConstraint: NSLayoutConstraint!
    private(set) var textWidthConstraint: NSLayoutConstraint!
    private(set) var paginatedTextHeightConstraint: NSLayoutConstraint!
    private(set) var scrollingTextHeightConstraint: NSLayoutConstraint!
    private var textConstraints: [NSLayoutConstraint] = []

    private(set) var kind: Kind = .text

    var isDisplayingText: Bool { kind == .text }
    var onPDFPageReady: ((Bool) -> Void)?

    init(
        readerView: UIView,
        scrollView: UIScrollView,
        textView: UITextView
    ) {
        self.readerView = readerView
        self.scrollView = scrollView
        self.textView = textView
    }

    func install() {
        textView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(textView)

        textLeadingConstraint = textView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor)
        textTrailingConstraint = textView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor)
        textWidthConstraint = textView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        textConstraints = [
            textLeadingConstraint,
            textTrailingConstraint,
            textView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            textWidthConstraint,
        ]
        NSLayoutConstraint.activate(textConstraints)
        paginatedTextHeightConstraint = textView.heightAnchor.constraint(equalToConstant: 1)
        scrollingTextHeightConstraint = textView.heightAnchor.constraint(equalToConstant: 1)
        mount(.text)
    }

    func mount(_ source: Source) {
        switch source {
        case .text:
            mountText()
        case let .pdf(url):
            mountPDF(at: url)
        }
    }

    enum Source {
        case text
        case pdf(URL)
    }

    func setTextMargins(_ margin: CGFloat) {
        textLeadingConstraint.constant = margin
        textTrailingConstraint.constant = -margin
        textWidthConstraint.constant = -2 * margin
    }

    private func mountText() {
        removePDFIfNeeded()
        NSLayoutConstraint.activate(textConstraints)
        scrollView.isHidden = false
        textView.isHidden = false
        textView.isUserInteractionEnabled = true
        kind = .text
    }

    private func mountPDF(at url: URL) {
        removePDFIfNeeded()
        pdfMountGeneration &+= 1
        let generation = pdfMountGeneration
        NSLayoutConstraint.deactivate(textConstraints)
        textView.isHidden = true
        textView.isUserInteractionEnabled = false
        scrollView.isHidden = true
        let pdfView = ReaderPDFView(frame: .zero)
        let presentation = ReaderPDFPresentation(view: pdfView, bookID: pdfContext?.bookID ?? url.lastPathComponent,
            defaults: pdfContext?.defaults ?? .standard, settings: pdfContext?.settings, player: pdfContext?.player)
        presentation.onToggleChrome = pdfContext?.toggleChrome
        presentation.onPlayFrom = pdfContext?.playFrom
        presentation.onPositionChanged = pdfContext?.positionChanged
        presentation.onFollowPauseChanged = pdfContext?.followPauseChanged
        pdfPresentation = presentation
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        readerView.addSubview(pdfView)
        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])
        let loadingIndicator = UIActivityIndicatorView(style: .large)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.startAnimating()
        readerView.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: readerView.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: readerView.centerYAnchor),
        ])
        self.pdfView = pdfView
        self.pdfLoadingIndicator = loadingIndicator
        kind = .pdf
        pdfPreparationTask = Task { [weak self, weak pdfView] in
            let prepared = await Task.detached(priority: .userInitiated) {
                let normalized = PdfReadingPageNormalizer.normalizedDocument(from: url)
                return (document: normalized ?? PDFDocument(url: url), normalized: normalized != nil)
            }.value
            guard let self,
                  self.pdfMountGeneration == generation,
                  self.pdfView === pdfView
            else {
                return
            }
            let presentation = self.pdfPresentation
            let mapsNarration = !prepared.normalized && prepared.document != nil
            presentation?.show(document: prepared.document, mapsNarration: mapsNarration)
            self.pdfLoadingIndicator?.stopAnimating()
            self.pdfLoadingIndicator?.removeFromSuperview()
            self.pdfLoadingIndicator = nil
            DispatchQueue.main.async { [weak self, weak pdfView] in
                guard let self,
                      self.pdfMountGeneration == generation,
                      self.pdfView === pdfView,
                      pdfView?.document?.pageCount ?? 0 > 0
                else {
                    return
                }
                self.onPDFPageReady?(prepared.normalized)
            }
            guard mapsNarration else { return }
            let map = await Task.detached(priority: .userInitiated) {
                ReaderPDFPresentation.narrationMap(of: url)
            }.value
            guard self.pdfMountGeneration == generation, self.pdfView === pdfView else { return }
            presentation?.finishMappingNarration(map)
        }
    }

    private func removePDFIfNeeded() {
        pdfPreparationTask?.cancel()
        pdfPreparationTask = nil
        pdfLoadingIndicator?.stopAnimating()
        pdfLoadingIndicator?.removeFromSuperview()
        pdfLoadingIndicator = nil
        pdfPresentation?.persistPosition()
        pdfPresentation = nil
        pdfView?.removeFromSuperview()
        pdfView = nil
    }
}
#endif
