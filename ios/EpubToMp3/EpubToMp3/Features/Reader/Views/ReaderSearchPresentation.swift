#if os(iOS)
import UIKit

/// Owns one book-scoped search request; the viewport owns revealing a result.
@MainActor
final class ReaderSearchPresentation {
    private let document: ReaderBookDocument
    private let composition: ReaderViewComposition
    private let persist: () -> Void
    private let showChapter: (Int) -> Void
    private let present: (UIViewController) -> Void
    private let isCurrentBook: () -> Bool
    private let session = ReaderSearchSession()
    private weak var prompt: UIAlertController?

    init(document: ReaderBookDocument, composition: ReaderViewComposition,
         persist: @escaping () -> Void, showChapter: @escaping (Int) -> Void,
         present: @escaping (UIViewController) -> Void, isCurrentBook: @escaping () -> Bool) {
        self.document = document
        self.composition = composition
        self.persist = persist
        self.showChapter = showChapter
        self.present = present
        self.isCurrentBook = isCurrentBook
    }

    func cancel() {
        session.cancel()
        prompt?.dismiss(animated: false)
        prompt = nil
    }

    func waitForCompletion() async { await session.task?.value }

    func promptSearch() {
        guard isCurrentBook(), prompt == nil else { return }
        cancel()
        guard composition.contentSurface.kind == .text else {
            showMessage("reader.search.unavailable")
            return
        }
        let alert = UIAlertController(title: L10n.string("reader.search.placeholder"),
            message: document.fulltext == nil ? L10n.string("reader.search.currentChapter") : nil,
            preferredStyle: .alert)
        alert.addTextField {
            $0.returnKeyType = .search
            $0.autocapitalizationType = .none
            $0.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel) { [weak self] _ in
            self?.session.cancel()
            self?.prompt = nil
        })
        let action = UIAlertAction(title: L10n.string("common.ok"), style: .default) { [weak self, weak alert] _ in
            guard let query = alert?.textFields?.first?.text else { return }
            alert?.dismiss(animated: true) { [weak self] in
                self?.prompt = nil
                self?.performSearch(query: query)
            }
        }
        action.isEnabled = false
        alert.addAction(action)
        alert.preferredAction = action
        if let field = alert.textFields?.first {
            field.addAction(UIAction { [weak action, weak field] _ in
                action?.isEnabled = !(field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }, for: .editingChanged)
        }
        prompt = alert
        present(alert)
    }

    func performSearch(query: String) {
        session.cancel()
        guard isCurrentBook(), !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard composition.contentSurface.kind == .text else { showMessage("reader.search.unavailable"); return }
        session.search(query, document: document, viewport: self)
    }

    private func showMessage(_ key: String) {
        let alert = UIAlertController(title: L10n.string("reader.search"), message: L10n.string(key), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string("common.ok"), style: .default))
        present(alert)
    }
}

extension ReaderSearchPresentation: ReaderSearchViewport {
    var searchLoadIdentity: AnyHashable? { document.loadGenerationID }
    var isSearchedBookCurrent: Bool { isCurrentBook() }
    var renderedSearchText: String { composition.textView.attributedText?.string ?? "" }
    func showSearchChapter(_ position: Int) { showChapter(position) }
    func layoutSearchViewport() { composition.view.layoutIfNeeded() }
    func captureSearchViewport() -> () -> Void {
        let offset = composition.scrollView.contentOffset
        return { [composition] in composition.scrollView.setContentOffset(offset, animated: false) }
    }
    func revealSearchResult(_ range: NSRange) -> Bool { composition.textViewport.reveal(range) }
    func willLeaveSearchOrigin() {}
    func didFindSearchResult() { persist() }
    func didFindNoSearchResult() { showMessage("reader.search.noResults") }
}
#endif
