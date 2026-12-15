#if os(macOS)
import AppKit
import PDFKit

extension MacReaderTextPresentation {
    func persistReadingProgress() {
        guard activeBookOpenJourneyID == nil || (activePreparedChapter != nil && hasRestoredInitialPosition),
              !isRestoringInitialPosition,
              let bookId = currentBookId, let documentView = contentScrollView.documentView else { return }
        let clipView = contentScrollView.contentView
        let scrollable = max(documentView.frame.height - clipView.bounds.height, 1)
        let fraction = min(max(clipView.bounds.origin.y / scrollable, 0), 1)
        guard ReaderPositionTransaction.save(
            bookID: bookId, chapterIndex: selectedChapter, chapterCount: fulltext?.chapters.count,
            restoreResolved: hasRestoredInitialPosition, offsetFraction: fraction,
            characterOffset: visiblePassage()?.character, policy: positionPolicy) else { return }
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

    /// The saved fraction, unless the text was laid out differently since and the saved line is elsewhere now.
    private func offset(restoring entry: ReaderProgressStore.Entry, maximumY: CGFloat) -> CGFloat {
        let byFraction = pageAligned(entry.offsetFraction * maximumY)
        guard let character = entry.characterOffset, contentScrollView.documentView === textView,
              character < textView.string.utf16.count,
              let byLine = offset(showing: Passage(chapter: selectedChapter, character: character,
                                                   offsetFromLine: 0, restoredOffset: 0), maximumY: maximumY),
              let line = MacReaderTextLayout.lineRect(forCharacterAt: character, in: textView),
              abs(byLine - byFraction) > line.height * 2 else { return byFraction }
        return byLine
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
                clipView.scroll(to: NSPoint(x: 0, y: self.offset(restoring: entry, maximumY: scrollable)))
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
