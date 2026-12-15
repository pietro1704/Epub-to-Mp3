import Foundation

/// The screen side of a text search: what is rendered, and how to move it.
@MainActor
protocol ReaderSearchViewport: AnyObject {
    /// Changes when the book is loaded again.
    var searchLoadIdentity: AnyHashable? { get }
    var isSearchedBookCurrent: Bool { get }
    var renderedSearchText: String { get }
    func showSearchChapter(_ position: Int)
    func layoutSearchViewport()
    /// Returns how to put the viewport back where it is now.
    func captureSearchViewport() -> () -> Void
    /// False when the range cannot be shown.
    func revealSearchResult(_ range: NSRange) -> Bool
    /// The search is about to leave the current chapter for a candidate.
    func willLeaveSearchOrigin()
    func didFindSearchResult()
    func didFindNoSearchResult()
}

/// One cancellable text search for Mac, iPhone and iPad. The current chapter is matched against
/// what the screen shows; the parser text of the others only picks candidates, each checked
/// after rendering. Without a match the reader returns to where it was.
@MainActor
final class ReaderSearchSession {
    /// The Mac also keeps its PDF search here.
    var task: Task<Void, Never>?
    private var requestID = UUID()

    deinit { task?.cancel() }

    func cancel() {
        requestID = UUID()
        task?.cancel()
    }

    func search(_ query: String, document: ReaderDocument, viewport: ReaderSearchViewport) {
        cancel()
        guard viewport.isSearchedBookCurrent,
              !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let request = requestID
        let identity = viewport.searchLoadIdentity
        let origin = document.selectedChapter
        let restore = viewport.captureSearchViewport()
        var chapters = document.fulltext?.chapters.enumerated().map {
            ReaderBookSearch.Chapter(position: $0.offset, text: $0.element.text)
        } ?? []
        // Before the whole book is read, only the chapter on screen is searched.
        let displayed = viewport.renderedSearchText
        if let index = chapters.firstIndex(where: { $0.position == origin }) {
            chapters[index] = .init(position: origin, text: displayed)
        } else if !displayed.isEmpty {
            chapters = [.init(position: origin, text: displayed)]
        }
        guard !chapters.isEmpty else { return }
        let sources = chapters
        task = Task { [weak self, weak viewport, weak document] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                ReaderBookSearch.candidates(query: query, chapters: sources, startingAt: origin,
                    isCancelled: { Task.isCancelled })
            }
            let candidates = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard let self, let viewport, let document, !Task.isCancelled, requestID == request,
                  viewport.isSearchedBookCurrent, viewport.searchLoadIdentity == identity,
                  document.selectedChapter == origin else { return }
            if candidates.contains(where: { $0 != origin }) { viewport.willLeaveSearchOrigin() }
            for chapter in candidates {
                if chapter != document.selectedChapter {
                    document.selectedChapter = chapter
                    viewport.showSearchChapter(chapter)
                }
                viewport.layoutSearchViewport()
                // The range must come from the rendered text, whose offsets differ from the parser text.
                guard let range = ReaderBookSearch.firstRange(query: query, in: viewport.renderedSearchText),
                      viewport.revealSearchResult(range) else { continue }
                viewport.didFindSearchResult()
                return
            }
            if document.selectedChapter != origin {
                document.selectedChapter = origin
                viewport.showSearchChapter(origin)
                viewport.layoutSearchViewport()
                restore()
            }
            viewport.didFindNoSearchResult()
        }
    }
}
