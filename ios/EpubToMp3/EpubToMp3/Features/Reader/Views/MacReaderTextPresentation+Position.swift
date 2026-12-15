#if os(macOS)
import AppKit
import PDFKit

extension MacReaderTextPresentation {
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
        let saved = hasRestoredInitialPosition ? nil : ReaderProgressStore.read(bookId: bookId)
        // A saved offset belongs to the saved chapter only.
        let entry = saved?.chapterIndex == selectedChapter ? saved : nil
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
}
#endif
