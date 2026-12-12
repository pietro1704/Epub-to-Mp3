part of 'instant_reader_view.dart';

/// In-book links: footnote previews, jumps to another chapter and broken-link notices.
extension _InstantReaderLinks on _InstantReaderViewState {
  void _openLink(String? href, FulltextChapter chapter) {
    final destination = ReaderLinkResolver.destination(
      href,
      currentChapter: chapter,
      chapters: widget.fulltext.chapters,
    );
    switch (destination) {
      case ReaderLinkExternal(:final uri):
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      case ReaderLinkChapter(:final position, :final fragment):
        final target = widget.fulltext.chapters[position];
        final anchors = target.anchors;
        final offset = fragment == null ? null : anchors?[fragment];
        if (fragment != null && anchors != null && offset == null) {
          // The book records every element id of the chapter: an id it lacks is a broken link.
          _noticeBrokenLink();
          return;
        }
        unawaited(
          _previewLink(
            target,
            position,
            offset,
            targetIsNote: linkLeadsToNote(chapter, href),
          ),
        );
      case ReaderLinkUnresolved():
        _noticeBrokenLink();
    }
  }

  void _noticeBrokenLink() {
    _messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.readerLinkUnavailable),
      ),
    );
  }

  Future<void> _previewLink(
    FulltextChapter target,
    int position,
    int? offset, {
    required bool targetIsNote,
  }) async {
    final preview = notePreviewText(target, offset);
    // A same-chapter note needs no jump; a note elsewhere or a plain cross-reference keeps it.
    final offersJump = noteShowsJump(
      originPosition: _currentChapterIndex,
      targetPosition: position,
      targetIsNote: targetIsNote,
    );
    final screenHeight = MediaQuery.sizeOf(context).height;
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: noteSheetMaxHeight(screenHeight)),
      builder: (sheet) => SafeArea(
        child: Padding(
          key: const ValueKey('reader-note-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                target.displayTitle,
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(child: SingleChildScrollView(child: Text(preview))),
              if (offersJump) ...[
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey('reader-link-preview-go'),
                  onPressed: () => Navigator.of(sheet).pop(true),
                  child: Text(
                    AppLocalizations.of(sheet)!.readerLinkGoToPosition,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;
    _update(() {
      _currentChapterIndex = position;
      _requestedSourceOffset = offset;
    });
    _savePosition();
  }
}
