part of 'instant_reader_view.dart';

/// The contents panel with its per-chapter rename, download and removal actions.
extension _InstantReaderContents on _InstantReaderViewState {
  Future<void> _showContents() async {
    final t = AppLocalizations.of(context)!;
    final bookId = widget.bookId;
    final nameStore = ref.read(chapterNameStoreProvider);
    // Overrides arrive after the panel opens, so a slow disk never delays the contents list.
    final names = ValueNotifier<Map<int, String>>(const {});
    if (bookId != null && nameStore != null) {
      nameStore
          .load(bookId)
          .then(
            (loaded) => names.value = loaded,
            onError: (_) => names.value = const <int, String>{},
          );
    }
    _showPanel(
      Consumer(
        builder: (context, ref, _) {
          final audio = bookId == null
              ? const <int, ChapterAudioState>{}
              : ref.watch(bookChapterAudioProvider(bookId)).value ??
                    const <int, ChapterAudioState>{};
          final chapterRows = bookId == null
              ? const ChapterRows.empty()
              : ref.watch(bookChapterRowsProvider(bookId)).value ??
                    const ChapterRows.empty();
          return Material(
            child: SafeArea(
              child: Column(
                children: [
                  ListTile(
                    title: Text(t.tableOfContents),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.downloadActions != null) ...[
                          _downloadAllButton(audio),
                          _downloadMenu(audio),
                        ],
                        if (audio.isNotEmpty && bookId != null)
                          IconButton(
                            tooltip: t.tocRemoveDownloads,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _confirmRemoveAudio(bookId),
                          ),
                        IconButton(
                          tooltip: MaterialLocalizations.of(context)
                              .closeButtonTooltip,
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ValueListenableBuilder<Map<int, String>>(
                      valueListenable: names,
                      builder: (context, overrides, _) {
                        final rows = readerTocRows(
                          widget.fulltext,
                          names: overrides,
                        );
                        // One entry only: of those in the current chapter, the last
                        // one the reader has reached. A child follows its parents.
                        final here = rows.indexWhere(
                          (row) => row.chapterIndex == _currentChapterIndex,
                        );
                        final reached = rows.lastIndexWhere(
                          (row) =>
                              row.chapterIndex == _currentChapterIndex &&
                              (row.anchorOffset ?? 0) <= _visibleTextOffset,
                        );
                        final current = reached < 0 ? here : reached;
                        return ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, position) {
                            final row = rows[position];
                            final index = row.chapterIndex;
                            return ListTile(
                              onLongPress:
                                  index == null ||
                                      row.anchorOffset != null ||
                                      bookId == null ||
                                      nameStore == null
                                  ? null
                                  : () async {
                                      final chapter =
                                          widget.fulltext.chapters[index].index;
                                      final result = await _askChapterName(
                                        row.title,
                                        overrides.containsKey(chapter),
                                      );
                                      if (result == null || !mounted) return;
                                      final updated = await nameStore.set(
                                        bookId,
                                        chapter,
                                        result.isEmpty ? null : result,
                                      );
                                      names.value = updated;
                                    },
                              contentPadding: EdgeInsetsDirectional.only(
                                start: 16.0 + 16 * row.level,
                                end: 16,
                              ),
                              selected: position == current,
                              enabled: index != null,
                              title: Text(row.title),
                              subtitle: switch (index == null ||
                                      row.anchorOffset != null ||
                                      widget.downloadActions == null
                                  ? null
                                  : chapterRowSubtitle(
                                      t,
                                      chapterRows.of(index).subtitle,
                                    )) {
                                final text? => Text(text),
                                null => null,
                              },
                              trailing:
                                  index == null ||
                                      row.anchorOffset != null ||
                                      widget.downloadActions == null
                                  ? null
                                  : ChapterRowControl(
                                      row: chapterRows.of(index),
                                      onDownload: () => widget.downloadActions!
                                          .downloadChapter(index),
                                      onRemove: () => _confirmRemoveChapter(
                                        index,
                                        row.title,
                                      ),
                                    ),
                              onTap: index == null
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      _jumpToChapter(
                                        index,
                                        contentsOffset: row.anchorOffset,
                                      );
                                    },
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Null when cancelled, an empty string to restore the automatic name, else the new name.
  Future<String?> _askChapterName(String current, bool renamed) {
    final t = AppLocalizations.of(context)!;
    final controller = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.chapterRename),
        content: TextField(
          key: const ValueKey('chapter-rename-field'),
          controller: controller,
          autofocus: true,
          maxLength: 200,
          onSubmitted: (value) => Navigator.pop(dialog, value.trim()),
        ),
        actions: [
          if (renamed)
            TextButton(
              key: const ValueKey('chapter-rename-reset'),
              onPressed: () => Navigator.pop(dialog, ''),
              child: Text(t.chapterRenameReset),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
          ),
          TextButton(
            key: const ValueKey('chapter-rename-save'),
            onPressed: () => Navigator.pop(dialog, controller.text.trim()),
            child: Text(t.chapterRenameSave),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  /// Download every chapter, then the whole book's progress while it converts.
  Widget _downloadAllButton(Map<int, ChapterAudioState> audio) {
    final t = AppLocalizations.of(context)!;
    final total = widget.fulltext.chapters.length;
    final ready = audio.values
        .where((s) => s == ChapterAudioState.ready)
        .length;
    if (audio.containsValue(ChapterAudioState.converting)) {
      return Row(
        key: const ValueKey('contents-download-progress'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: ready == 0 ? null : ready / total,
            ),
          ),
          const SizedBox(width: 8),
          Text('$ready/$total'),
        ],
      );
    }
    if (ready >= total) return const SizedBox.shrink();
    return IconButton(
      key: const ValueKey('contents-download-all'),
      tooltip: t.tocDownloadAll,
      icon: const Icon(Icons.download),
      onPressed: () => unawaited(widget.downloadActions!.downloadAll()),
    );
  }

  Widget _downloadMenu(Map<int, ChapterAudioState> audio) {
    final t = AppLocalizations.of(context)!;
    final actions = contentsDownloadActions(
      audio,
      widget.fulltext.chapters.length,
    );
    if (actions.isEmpty) return const SizedBox.shrink();
    final bulk = widget.downloadActions!;
    return PopupMenuButton<ContentsDownloadAction>(
      popUpAnimationStyle: kMenuAnimationStyle,
      key: const ValueKey('contents-download-menu'),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) {
        switch (action) {
          case ContentsDownloadAction.downloadAll:
            unawaited(bulk.downloadAll());
          case ContentsDownloadAction.cancel:
            unawaited(bulk.cancel());
          case ContentsDownloadAction.retryFailed:
            final first = firstFailedChapter(audio);
            if (first != null) unawaited(bulk.retryFrom(first));
        }
        Navigator.pop(context);
      },
      itemBuilder: (_) => [
        for (final action in actions)
          PopupMenuItem(
            value: action,
            child: Text(switch (action) {
              ContentsDownloadAction.downloadAll => t.tocDownloadAll,
              ContentsDownloadAction.cancel => t.tocCancelDownloads,
              ContentsDownloadAction.retryFailed => t.tocRetryFailed,
            }),
          ),
      ],
    );
  }

  Future<void> _confirmRemoveChapter(int index, String title) async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.tocRemoveDownload),
        content: Text(t.tocRemoveDownloadMessage(title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.downloadActions?.removeChapter(index);
  }

  Future<void> _confirmRemoveAudio(String bookId) async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.tocRemoveDownloads),
        content: Text(t.tocRemoveDownloadsMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref
        .read(bookDerivedDataRemoverProvider)
        .removeAudio(bookId, player: ref.read(globalAudioPlayerProvider));
    if (mounted) Navigator.pop(context);
  }
}
