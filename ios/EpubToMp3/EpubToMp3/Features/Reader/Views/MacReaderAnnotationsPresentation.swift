#if os(macOS)
import AppKit
import PDFKit

@MainActor
final class MacReaderAnnotationsPresentation: NSObject {
    private let document: MacReaderDocument
    private let composition: MacReaderViewComposition
    private let bookmarkStore: BookmarkStore
    private let persistReadingProgress: () -> Void
    private let showChapter: (Int) -> Void
    private(set) var searchTask: Task<Void, Never>?
    /// The narration highlight keeps a PDF search result painted; set by the reader that owns it.
    var showPDFSearchResult: ((PDFSelection) -> Void)?
    var showPDFRecognizedResult: ((NSRange, PDFPage) -> Void)?
    private var pdfView: MacReaderPDFView? { composition.contentScrollView.documentView as? MacReaderPDFView }
    private var textView: MacReaderTextView { composition.textView }
    private var view: NSView { composition.view }
    private var selectedChapter: Int {
        get { document.selectedChapter }
        set { document.selectedChapter = newValue }
    }
    private var fulltext: EbookFulltext? {
        get { document.fulltext }
        set { document.fulltext = newValue }
    }
    private var currentBookId: String? {
        get { document.currentBookId }
        set { document.currentBookId = newValue }
    }

    init(document: MacReaderDocument, composition: MacReaderViewComposition, bookmarkStore: BookmarkStore,
         persistProgress: @escaping () -> Void, showChapter: @escaping (Int) -> Void) {
        self.document = document
        self.composition = composition
        self.bookmarkStore = bookmarkStore
        persistReadingProgress = persistProgress
        self.showChapter = showChapter
        super.init()
    }

    private func chapter(at index: Int) -> EbookFulltext.Chapter? { document.chapter(at: index) }

    func handleReaderLink(_ url: URL, linkText: String) -> Bool {
        guard let fulltext, let chapter = fulltext.chapters[safe: selectedChapter] else {
            return true
        }
        switch ReaderLinkResolver.destination(
            for: url,
            linkText: linkText,
            currentChapter: chapter,
            chapters: fulltext.chapters
        ) {
        case .footnote(let footnote):
            showFootnote(footnote)
            return true
        case .external:
            return false
        case .chapter, .unresolved:
            // As on the iPhone, only an exact target navigates; a title guess does not.
            if let target = ReaderLinkResolver.internalTarget(for: url, currentChapter: chapter,
                                                              chapters: fulltext.chapters) {
                showPreview(of: target, from: url, in: chapter, chapters: fulltext.chapters)
            } else {
                showUnavailableLink()
            }
            return true
        }
    }

    /// As on the iPhone, the destination is shown first; only "Go to position" navigates.
    private func showPreview(of target: ReaderLinkResolver.InternalTarget, from url: URL, in origin: EbookFulltext.Chapter,
                             chapters: [EbookFulltext.Chapter]) {
        let chapter = chapters[target.chapterPosition]
        let body = preview(of: target, in: chapter) ?? (target.fragment == nil ? chapter.text : "")
        guard let window = view.window, !body.isEmpty else { return showUnavailableLink() }
        let alert = NSAlert()
        alert.messageText = chapter.displayTitle
        alert.accessoryView = MacReaderNoteAccessory.makeScrollView(text: body, containerHeight: window.frame.height)
        // A same-chapter note needs no jump; a note elsewhere or a plain cross-reference keeps it.
        let offersJump = ReaderNoteSheetSizing.showsJump(originChapter: selectedChapter, targetChapter: target.chapterPosition,
            targetIsNote: ReaderNoteTarget.isNote(url: url, in: origin))
        if offersJump { alert.addButton(withTitle: L10n.string("reader.link.goToPosition")) }
        alert.addButton(withTitle: L10n.string("common.close"))
        let origin = selectedChapter
        let bookID = currentBookId
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, offersJump, response == .alertFirstButtonReturn,
                  currentBookId == bookID, selectedChapter == origin else { return }
            // The preview sheet is still closing; a failed anchor needs the window free for its notice.
            alert.window.orderOut(nil)
            follow(target, in: chapters)
        }
    }

    private func follow(_ target: ReaderLinkResolver.InternalTarget, in chapters: [EbookFulltext.Chapter]) {
        let origin = selectedChapter
        let clipView = composition.contentScrollView.contentView
        let offset = clipView.bounds.origin
        persistReadingProgress()
        selectedChapter = target.chapterPosition
        showChapter(target.chapterPosition)
        guard target.fragment != nil else { return }
        view.layoutSubtreeIfNeeded()
        if let preview = preview(of: target, in: chapters[target.chapterPosition]),
           let range = ReaderAnchorRange.anchoredRange(preview: preview,
               marked: markedText(of: target, in: chapters[target.chapterPosition]),
               marker: EpubAnchorFragment.marker, in: textView.string) {
            composition.showCharacter(at: range.location)
            persistReadingProgress()
        } else {
            selectedChapter = origin
            showChapter(origin)
            view.layoutSubtreeIfNeeded()
            clipView.scroll(to: offset)
            composition.contentScrollView.reflectScrolledClipView(clipView)
            showUnavailableLink()
        }
    }

    /// The anchored element as the reader renders it, so inline markup matches the chapter text.
    private func preview(of target: ReaderLinkResolver.InternalTarget, in chapter: EbookFulltext.Chapter) -> String? {
        target.html.map { plainRendering(of: $0, in: chapter) }
    }

    private func markedText(of target: ReaderLinkResolver.InternalTarget, in chapter: EbookFulltext.Chapter) -> String? {
        guard let fragment = target.fragment, let html = chapter.html else { return nil }
        return EpubAnchorFragment.markedDocument(identifier: fragment, in: html)
            .map { plainRendering(of: $0, in: chapter) }
    }

    private func plainRendering(of html: String, in chapter: EbookFulltext.Chapter) -> String {
        let rendered = EpubHtmlRenderer.render(html: html, css: chapter.css,
            textSettings: ReaderTextSettings(settings: composition.settings),
            fontDirectoryURL: nil, resources: chapter.resources)
        return rendered.map { String($0.characters) } ?? EpubHtmlRenderer.plainText(from: html)
    }

    private func showUnavailableLink() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.link.title")
        alert.informativeText = L10n.string("reader.link.unavailable")
        alert.addButton(withTitle: L10n.string("common.ok"))
        alert.beginSheetModal(for: window)
    }

    // MARK: - Selection → bookmark/highlight/note

var onPlayFromHere: ((Int, Double, String?) -> Void)?
private lazy var highlightEditor = ReaderHighlightEditor(store: bookmarkStore)

func repaintSavedHighlights(chapterIndex: Int) {
    guard let bookID = currentBookId, let storage = textView.textStorage else { return }
    let selection = textView.selectedRange()
    storage.setAttributedString(ReaderSavedHighlights.repaint(storage,
        highlights: highlightEditor.highlights(bookID: bookID, chapterIndex: chapterIndex)))
    textView.setSelectedRange(selection)
}

func buildSelectionMenuItems(range: NSRange) -> [NSMenuItem] {
    guard let bookID = currentBookId, let storage = textView.textStorage,
          let selection = highlightEditor.selection(range: range, in: storage, bookID: bookID,
              chapterIndex: selectedChapter, chapterTitle: chapter(at: selectedChapter)?.displayTitle ?? "") else { return [] }
    func item(_ key: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: L10n.string(key), action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = selection
        return item
    }
    let play = item("reader.action.playFromHere", #selector(playFromSelection(_:)))
    let change = item(selection.existing == nil ? "reader.action.highlight" : "reader.action.removeHighlight",
                      #selector(highlightSelectionFromMenu(_:)))
    let note = item("reader.action.addNote", #selector(addNoteForSelectionFromMenu(_:)))
    let more = NSMenuItem(title: L10n.string("reader.selection.more"), action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    // Inside a saved highlight, removing it stays on the first level.
    let isSaved = selection.existing != nil
    if !isSaved { submenu.addItem(change) }
    submenu.addItem(note)
    if let language = selectionLanguageMenuItem(range: range) { submenu.addItem(language) }
    more.submenu = submenu
    return isSaved ? [play, change, more] : [play, more]
}

private func currentSelection(_ sender: NSMenuItem) -> ReaderHighlightEditor.Selection? {
    guard let selection = sender.representedObject as? ReaderHighlightEditor.Selection,
          ReaderHighlightEditor.isCurrent(selection, bookID: currentBookId, chapterIndex: selectedChapter) else { return nil }
    return selection
}

@objc private func playFromSelection(_ sender: NSMenuItem) {
    guard let selection = currentSelection(sender), let storage = textView.textStorage,
          let source = chapter(at: selectedChapter) else { return }
    let range = highlightEditor.playbackRange(for: selection, in: storage)
    guard let ratio = ReaderSavedHighlights.playbackRatio(selection: range, rendered: textView.string,
        source: source.text) else { return }
    let anchor = ReaderSavedHighlights.playbackAnchor(selection: range, rendered: textView.string)
    // Play from here leaves the selection mode: no selection stays behind the narration.
    textView.setSelectedRange(NSRange(location: textView.selectedRange().location, length: 0))
    onPlayFromHere?(source.zeroBasedEpubIndex, ratio, anchor)
}

@objc private func highlightSelectionFromMenu(_ sender: NSMenuItem) {
    guard let selection = currentSelection(sender) else { return }
    highlightEditor.toggleHighlight(selection)
    repaintSavedHighlights(chapterIndex: selection.chapterIndex)
}

@objc private func addNoteForSelectionFromMenu(_ sender: NSMenuItem) {
    guard let selection = currentSelection(sender) else { return }
    promptForNote(selection)
}

private func selectionLanguageMenuItem(range: NSRange) -> NSMenuItem? {
    guard let bookID = currentBookId, let source = chapter(at: selectedChapter),
          let scope = ReaderLanguageSelection.passage(rendered: textView.string, range: range,
              source: source.text, chapterIndex: source.zeroBasedEpubIndex) else { return nil }
    let item = NSMenuItem(title: L10n.string("language.passage"), action: #selector(changeSelectionLanguage(_:)), keyEquivalent: "")
    item.target = self
    item.representedObject = ReaderLanguageSelectionContext(bookID: bookID, readerChapter: selectedChapter, scope: scope)
    return item
}

@objc private func changeSelectionLanguage(_ sender: NSMenuItem) {
    guard let context = sender.representedObject as? ReaderLanguageSelectionContext,
          context.bookID == currentBookId, context.readerChapter == selectedChapter else { return }
    Task { [weak self] in
        await BookLanguagePicker.edit(bookID: context.bookID, passage: context.scope, isCurrent: { [weak self] in
            self?.currentBookId == context.bookID && self?.selectedChapter == context.readerChapter
        })
    }
}

    private func promptForNote(_ selection: ReaderHighlightEditor.Selection) {
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.action.addNote")
        alert.informativeText = selection.text
        alert.addButton(withTitle: L10n.string("common.save"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = L10n.string("reader.note.placeholder")
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Stored against the chapter the text was selected in, even if the reader moved on.
        highlightEditor.addNote(selection, note: field.stringValue)
        if ReaderHighlightEditor.isCurrent(selection, bookID: currentBookId, chapterIndex: selectedChapter) {
            repaintSavedHighlights(chapterIndex: selection.chapterIndex)
        }
    }

    // MARK: - Footnotes

    /// Native alert listing `{number, text}` pairs for the current
    /// chapter — no attempt to resolve a tap-to-jump from an inline
    /// reference (see the iOS `ReaderFootnotesSheet` doc comment for
    /// why that's fragile).
    func showFootnotes() {
        guard let footnotes = chapter(at: selectedChapter)?.footnotes, !footnotes.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.footnotes.title")
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 220))
        let textView = NSTextView(frame: scrollView.bounds)
        textView.isEditable = false
        textView.string = footnotes.enumerated()
            .map { "\($1.number ?? String($0 + 1)). \($1.text)" }
            .joined(separator: "\n\n")
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        alert.accessoryView = scrollView
        alert.addButton(withTitle: L10n.string("common.ok"))
        alert.runModal()
    }

    private func showFootnote(_ footnote: EbookFulltext.Footnote) {
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.footnotes.title")
        let numberPrefix = footnote.number.map { "\($0)\n\n" } ?? ""
        alert.accessoryView = MacReaderNoteAccessory.makeScrollView(
            text: numberPrefix + footnote.text, containerHeight: view.window?.frame.height ?? 800)
        alert.addButton(withTitle: L10n.string("common.ok"))
        if let window = view.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - In-chapter search

    func promptSearch() {
        let pdf = pdfView
        guard pdf != nil || fulltext != nil else { return }
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.search.placeholder")
        alert.addButton(withTitle: L10n.string("common.ok"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        if let pdf { searchPDF(pdf, query: field.stringValue) }
        else { performSearch(query: field.stringValue) }
    }

    /// As on the iPhone, a PDF shows the first match of the document.
    private func searchPDF(_ pdf: MacReaderPDFView, query: String) {
        searchTask?.cancel()
        guard pdfView === pdf, let document = pdf.document else { return }
        searchTask = Task { [weak self, weak pdf] in
            let hit = await ReaderPDFSearch.firstHit(query: query, in: document)
            guard let self, let pdf, !Task.isCancelled, pdfView === pdf, pdf.document === document else { return }
            guard let hit else { return showNoSearchResults() }
            guard let result = hit.selection else {
                pdf.go(to: hit.page)
                if let range = hit.recognized { showPDFRecognizedResult?(range, hit.page) }
                return
            }
            pdf.go(to: result)
            result.color = .systemYellow
            if let showPDFSearchResult { showPDFSearchResult(result) }
            else { pdf.highlightedSelections = [result] }
        }
    }

    func performSearch(query: String) {
        searchTask?.cancel()
        guard let book = fulltext, !book.chapters.isEmpty else { return }
        let origin = selectedChapter
        // The current chapter is matched against what the view shows; the
        // parser text of the others only picks candidates.
        let sources = book.chapters.enumerated().map {
            ReaderBookSearch.Chapter(position: $0.offset,
                                     text: $0.offset == origin ? textView.string : $0.element.text)
        }
        searchTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                ReaderBookSearch.candidates(query: query, chapters: sources, startingAt: origin,
                    isCancelled: { Task.isCancelled })
            }
            let candidates = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, fulltext?.jobId == book.jobId, selectedChapter == origin else { return }
            if !candidates.isEmpty { persistReadingProgress() }
            for chapter in candidates {
                if chapter != selectedChapter {
                    selectedChapter = chapter
                    showChapter(chapter)
                }
                // The selection range must come from the rendered text, whose
                // offsets differ from the parser text for HTML chapters.
                guard let range = ReaderBookSearch.firstRange(query: query, in: textView.string) else { continue }
                select(range)
                return
            }
            if selectedChapter != origin {
                selectedChapter = origin
                showChapter(origin)
            }
            showNoSearchResults()
        }
    }

    private func select(_ range: NSRange) {
        textView.setSelectedRange(range)
        if MacReaderTextLayout.showsColumns(textView),
           let height = textView.enclosingScrollView?.contentView.bounds.height,
           let line = MacReaderTextLayout.lineRect(forCharacterAt: range.location, in: textView) {
            textView.scroll(NSPoint(x: 0, y: (line.minY / height).rounded(.down) * height))
        } else if composition.settings.readerLayout.scrollsAcrossChapters {
            // Whole-book scroll: a match in a mounted neighbour must put the viewport top inside that chapter.
            // Scrolling it only just into view would leave the top in the chapter above, and settling would
            // then make that chapter active again and drop the selection.
            composition.showCharacter(at: range.location)
        } else {
            textView.scrollRangeToVisible(range)
        }
    }

    private func showNoSearchResults() {
        let alert = NSAlert()
        alert.messageText = L10n.string("reader.search.noResults")
        alert.addButton(withTitle: L10n.string("common.ok"))
        if let window = view.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

}

private extension Array {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
