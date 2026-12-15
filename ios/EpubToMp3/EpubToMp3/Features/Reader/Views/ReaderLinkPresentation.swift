#if os(iOS)
import UIKit

/// A preview never mounts another chapter. Only the explicit action may navigate,
/// after checking that the originating reader and load are still current.
@MainActor
final class ReaderLinkPresentation {
    private let document: ReaderBookDocument
    private let composition: ReaderViewComposition
    private let settings: AppSettings
    private let persist: () -> Void
    private let showChapter: (Int) -> Void
    private let present: (UIViewController) -> Void
    private let isCurrentBook: () -> Bool

    init(document: ReaderBookDocument, composition: ReaderViewComposition, settings: AppSettings,
         persist: @escaping () -> Void, showChapter: @escaping (Int) -> Void,
         present: @escaping (UIViewController) -> Void, isCurrentBook: @escaping () -> Bool) {
        self.document = document
        self.composition = composition
        self.settings = settings
        self.persist = persist
        self.showChapter = showChapter
        self.present = present
        self.isCurrentBook = isCurrentBook
    }

    /// Return true only for an external URL the system may open.
    func handle(_ url: URL, linkText: String) -> Bool {
        // A web link opens even from a reader that is no longer current.
        let outcome = ReaderLinkNavigation.resolve(url, linkText: linkText, document: document)
        if case .external = outcome { return true }
        guard isCurrentBook() else { return false }
        switch outcome {
        case .external: break
        case .preview(let link):
            guard let body = render(link.target.html, chapter: link.chapter), body.length > 0 else {
                unavailable()
                break
            }
            let origin = document.selectedChapter
            let generation = document.loadGenerationID
            let go: () -> Void = { [weak self] in
                guard let self, isCurrentBook(), document.loadGenerationID == generation,
                      document.selectedChapter == origin else { return }
                follow(link, body: body.string)
            }
            presentNote(ReaderLinkPreviewController(title: link.chapter.displayTitle, body: body,
                                                    navigate: link.offersJump ? go : nil))
        case .footnote(let note):
            let body = NSAttributedString(string: note.text, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label])
            let title = L10n.string("reader.footnotes.title") + (note.number.map { " · " + $0 } ?? "")
            presentNote(ReaderLinkPreviewController(title: title, body: body, navigate: nil))
        case .unavailable: unavailable()
        }
        return false
    }

    private func follow(_ link: ReaderLinkNavigation.Preview, body: String) {
        let found = ReaderLinkNavigation.follow(to: link.position, document: document, show: showChapter,
            layout: { composition.view.layoutIfNeeded() },
            captureViewport: {
                let offset = composition.scrollView.contentOffset
                return { [composition] in composition.scrollView.setContentOffset(offset, animated: false) }
            },
            reveal: {
                guard link.target.fragment != nil else {
                    composition.scrollView.setContentOffset(.zero, animated: false)
                    return true
                }
                guard let range = ReaderAnchorRange.anchoredRange(preview: body,
                    marked: markedText(of: link.target, in: link.chapter), marker: EpubAnchorFragment.marker,
                    in: composition.textView.attributedText?.string ?? "") else { return false }
                // The viewport owns canonical paginated navigation.
                return composition.textViewport.reveal(range)
            })
        if found { persist() } else { unavailable() }
    }

    private func presentNote(_ sheet: ReaderLinkPreviewController) {
        let navigation = UINavigationController(rootViewController: sheet)
        sheet.configureSheetPresentation(of: navigation, width: composition.view.bounds.width)
        present(navigation)
    }

    private func markedText(of target: ReaderLinkResolver.InternalTarget, in chapter: EbookFulltext.Chapter) -> String? {
        guard let fragment = target.fragment, let html = chapter.html else { return nil }
        return EpubAnchorFragment.markedDocument(identifier: fragment, in: html)
            .flatMap { render($0, chapter: chapter)?.string }
    }

    private func render(_ html: String?, chapter: EbookFulltext.Chapter) -> NSAttributedString? {
        if let html, let rendered = EpubHtmlRenderer.render(html: html, css: chapter.css, textSettings: ReaderTextSettings(settings: settings),
            fontDirectoryURL: document.registeredFontURLs.first?.deletingLastPathComponent(), resources: chapter.resources) {
            return NSAttributedString(rendered)
        }
        let fallback = html.map(EpubHtmlRenderer.plainText(from:)) ?? chapter.text
        guard !fallback.isEmpty else { return nil }
        return NSAttributedString(string: fallback, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label])
    }

    private func unavailable() {
        let alert = UIAlertController(title: L10n.string("reader.link.title"),
            message: L10n.string("reader.link.unavailable"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default))
        present(alert)
    }
}
#endif
