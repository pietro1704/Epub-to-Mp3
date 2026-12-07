part of 'instant_reader_view.dart';

extension _InstantReaderTools on _InstantReaderViewState {
  /// The recent tool, unless it cannot apply to this chapter, in which case the
  /// text appearance stands in without forgetting it.
  ReaderTool _shownTool(Chapter chapter) {
    final recent = ref.watch(readerRecentToolProvider);
    return _toolApplies(recent, chapter) ? recent : ReaderTool.appearance;
  }

  /// Footnotes stays listed like on the 16e (its panel says when the chapter has
  /// none); Listen needs a way to start listening.
  bool _toolApplies(ReaderTool tool, Chapter chapter) => switch (tool) {
    ReaderTool.listen => widget.onListenFrom != null,
    _ => true,
  };

  ({IconData icon, String label, VoidCallback run}) _toolDescriptor(
    ReaderTool tool,
    Chapter chapter,
    VoidCallback openVoicePicker,
  ) {
    final t = AppLocalizations.of(context)!;
    return switch (tool) {
      ReaderTool.appearance => (
        icon: Icons.text_format,
        label: t.readerAppearance,
        run: _showReaderSettings,
      ),
      ReaderTool.contents => (
        icon: Icons.list,
        label: t.tableOfContents,
        run: _showContents,
      ),
      ReaderTool.search => (
        icon: Icons.search,
        label: t.searchInBook,
        run: _showSearch,
      ),
      ReaderTool.footnotes => (
        icon: Icons.notes,
        label: t.readerFootnotes,
        run: () => _showFootnotes(chapter),
      ),
      ReaderTool.listen => (
        icon: Icons.play_arrow,
        label: t.play,
        run: () => unawaited(_listenTool(chapter)),
      ),
      ReaderTool.voiceModels => (
        icon: Icons.record_voice_over,
        label: t.readerVoiceModels,
        run: openVoicePicker,
      ),
    };
  }

  /// Tablet Android, Linux and Windows show every tool in the bar; a phone keeps the
  /// recent tool beside More.
  bool get _showsEveryTool {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux || TargetPlatform.windows => true,
      TargetPlatform.android => MediaQuery.sizeOf(context).shortestSide >= 600,
      _ => false,
    };
  }

  /// Tools shown as bar buttons for the width the bar has now; the rest go to More.
  /// Order and labels follow the Apple reader (the order of [ReaderTool]).
  List<ReaderTool> _barTools(Chapter chapter, double barWidth) {
    if (!_showsEveryTool) return [_shownTool(chapter)];
    const button = 48.0, back = 48.0, more = 48.0, titleMin = 120.0;
    final fit = ((barWidth - back - more - titleMin) / button).floor();
    final applicable = [
      for (final tool in ReaderTool.values)
        if (_toolApplies(tool, chapter)) tool,
    ];
    return applicable.take(fit.clamp(0, applicable.length)).toList();
  }

  List<Widget> _chromeTools(
    Chapter chapter,
    Color color,
    double barWidth,
    VoidCallback openVoicePicker,
  ) {
    final everyTool = _showsEveryTool;
    return [
      for (final tool in _barTools(chapter, barWidth))
        () {
          final descriptor = _toolDescriptor(tool, chapter, openVoicePicker);
          return IconButton(
            key: ValueKey(
              everyTool ? 'reader-tool-${tool.name}' : 'reader-recent-tool',
            ),
            icon: Icon(descriptor.icon, color: color),
            tooltip: descriptor.label,
            onPressed: descriptor.run,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          );
        }(),
    ];
  }

  /// The compact menu keeps all tools. Wide layouts only list the overflow.
  List<ReaderMenuEntry> _menuEntries(
    Chapter chapter,
    double barWidth,
    VoidCallback openVoicePicker,
  ) {
    final t = AppLocalizations.of(context)!;
    final shown = _showsEveryTool
        ? _barTools(chapter, barWidth).toSet()
        : const <ReaderTool>{};
    return [
      for (final tool in ReaderTool.values)
        if (!shown.contains(tool) && _toolApplies(tool, chapter))
          () {
            final descriptor = _toolDescriptor(tool, chapter, openVoicePicker);
            return ReaderMenuEntry(
              keyName: tool.name,
              icon: descriptor.icon,
              label: descriptor.label,
              tool: tool,
              onSelected: descriptor.run,
            );
          }(),
      ReaderMenuEntry(
        keyName: 'add-bookmark',
        icon: Icons.bookmark_add_outlined,
        label: t.addBookmark,
        onSelected: _addBookmark,
      ),
    ];
  }

  /// Start of the sentence being spoken, as an exact source position, or null
  /// when nothing audible belongs to this book. The audible chapter can differ
  /// from the shown one, so its measured speech alignment is read on demand.
  Future<ReaderListeningPosition?> _liveSentencePosition() async {
    final player = widget.player;
    final playerIndex = player?.currentIndexValue;
    if (player == null ||
        playerIndex == null ||
        player.currentBookId != widget.bookId) {
      return null;
    }
    final queueIndex = player.chapterIndexForPlayerIndex(playerIndex);
    if (queueIndex < 0 || queueIndex >= player.chapters.length) return null;
    // The audio queue names a chapter by its place in the book, which is not
    // the parser's FulltextChapter.index (that one starts at 1 for Rust books).
    final sourceIndex = player.chapters[queueIndex].index;
    if (sourceIndex < 0 || sourceIndex >= widget.fulltext.chapters.length) {
      return null;
    }
    final chapter = widget.fulltext.chapters[sourceIndex];
    final shown = identical(_resolveChapter(_currentChapterIndex), chapter);
    var measured = shown ? _measuredRange : null;
    final audio = player.currentAudioUri;
    final seconds = player.positionSeconds;
    if (measured == null && audio != null) {
      try {
        measured = (await MeasuredSpeechAlignment.read(audio))
            .rangeAt(seconds, chapter.text);
      } on Object {
        measured = null; // Missing metadata keeps sentence-only resume.
      }
    }
    return liveSentenceStart(
          chapter: chapter,
          position: sourceIndex,
          measured: measured,
          liveSentenceId: shown ? _liveSentenceId : null,
        ) ??
        queuedAudioSentenceStart(
          chapter: chapter,
          position: sourceIndex,
          audio: player.chapters[queueIndex],
          seconds: seconds,
          durationSeconds: player.durationSeconds,
          anchoredOffset: player.estimatedSourceOffsetAt(
            Duration(microseconds: (seconds * 1e6).round()),
          ),
        );
  }

  /// Listen tool: when the book's audio waits in another chapter than the one on screen, the
  /// person chooses between listening from here and going back to the audio; otherwise it
  /// listens from the visible text.
  Future<void> _listenTool(Chapter chapter) async {
    final player = widget.player;
    final position = widget.fulltext.chapters.indexOf(chapter);
    final audio =
        player != null &&
            !player.isPlaying &&
            player.currentBookId == widget.bookId
        ? await _liveSentencePosition()
        : null;
    if (!mounted) return;
    if (audio == null || position < 0) {
      _playFromHere(chapter, _visibleTextOffset);
      return;
    }
    // The audio is on the page shown (where its narration highlight sits): play acts directly.
    if (audio.chapterIndex == position &&
        _pageProbe.isOnPage(audio.textOffset)) {
      unawaited(player!.play());
      return;
    }
    final t = AppLocalizations.of(context)!;
    final seconds = player!.positionSeconds.floor();
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final reader = '${position + 1}',
        audioChapter = '${audio.chapterIndex + 1}';
    final backToAudio = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.resumeChoiceTitle),
        content: Text(t.resumeChoiceMessage(reader, audioChapter, time)),
        actions: [
          TextButton(
            key: const ValueKey('resume-choice-here'),
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.resumeChoiceFromHere(reader)),
          ),
          TextButton(
            key: const ValueKey('resume-choice-audio'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t.resumeChoiceBackToAudio(audioChapter, time)),
          ),
        ],
      ),
    );
    if (!mounted || backToAudio == null) return;
    if (backToAudio) {
      unawaited(player.play());
    } else {
      _playFromHere(chapter, _visibleTextOffset);
    }
  }

  /// "Play from here": the selection start becomes the listening start. The
  /// reader's offsets are UTF-16 into the chapter text; listening starts count
  /// Unicode scalars, so the position is converted exactly.
  void _playFromHere(Chapter chapter, int utf16Offset) {
    final position = widget.fulltext.chapters.indexOf(chapter);
    if (position < 0) return;
    try {
      unawaited(
        widget.onListenFrom!(
          ReaderListeningPosition.fromUtf16(
            position,
            chapter.text,
            utf16Offset,
          ),
        ),
      );
    } on FormatException {
      // A selection outside the chapter text starts nothing.
    }
  }

  /// Moves to the playing chapter named by a pending player request for this
  /// book. The request carries the chapter's place in the book, the axis of
  /// the audio queue, which is also the reader's own chapter axis.
  void _applyPlaybackJump(({String bookId, int chapterIndex})? request) {
    if (request == null || request.bookId != widget.bookId) return;
    ref.read(readerPlaybackJumpProvider.notifier).state = null;
    // The sentence itself, not the chapter top: the highlight may be released (paused) or
    // off (follow disabled), so it cannot be what turns the page.
    _jumpToChapter(
      request.chapterIndex,
      contentsOffset: _narratedOffset(request.chapterIndex),
    );
  }

  /// Where the audio is inside [chapter]; null when it is not playing that chapter.
  int? _narratedOffset(int chapter) {
    final player = widget.player;
    final index = player?.currentIndexValue;
    if (player == null ||
        index == null ||
        player.currentBookId != widget.bookId ||
        chapter < 0 ||
        chapter >= widget.fulltext.chapters.length) {
      return null;
    }
    final queue = player.chapterIndexForPlayerIndex(index);
    if (queue < 0 ||
        queue >= player.chapters.length ||
        player.chapters[queue].index != chapter) {
      return null;
    }
    return queuedAudioSentenceStart(
      chapter: widget.fulltext.chapters[chapter],
      position: chapter,
      audio: player.chapters[queue],
      seconds: player.positionSeconds,
      durationSeconds: player.durationSeconds,
      anchoredOffset: player.estimatedSourceOffsetAt(
        Duration(microseconds: (player.positionSeconds * 1e6).round()),
      ),
    )?.textOffset;
  }

  void _jumpToChapter(int index, {int? contentsOffset}) {
    if (index < 0 || index >= widget.fulltext.chapters.length) return;
    _update(() {
      _currentChapterIndex = index;
      _visibleTextOffset = 0;
      if (contentsOffset != null) {
        _requestedSourceOffset = contentsOffset;
        // Returning to the same entry after reading must restore its position.
        _contentsJumpCount++;
      }
    });
    _savePosition();
  }

  void _showPanel(Widget panel) {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= 720) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          alignment: Alignment.centerRight,
          child: SizedBox(width: 380, height: size.height * .85, child: panel),
        ),
      );
    } else {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SizedBox(height: size.height * .8, child: panel),
      );
    }
  }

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

  void _showFootnotes(Chapter chapter) {
    final t = AppLocalizations.of(context)!;
    final notes = chapter.footnotes ?? const <FulltextFootnote>[];
    _showPanel(
      Material(
        child: SafeArea(
          child: Column(
            children: [
              ListTile(
                title: Text(t.readerFootnotes),
                trailing: IconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              if (notes.isEmpty)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        t.readerFootnotesEmpty,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: notes.length,
                    itemBuilder: (context, index) {
                      final note = notes[index];
                      return ListTile(
                        leading: Text(note.number ?? '${index + 1}'),
                        title: SelectableText(note.text),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSearch() {
    _showPanel(
      ReaderSearchOverlay(
        chapters: widget.fulltext.chapters,
        startAtChapter: _currentChapterIndex,
        onJumpToChapter: _jumpToChapter,
        onJumpToPosition: (chapter, offset) {
          _jumpToChapter(chapter);
          _update(() => _requestedSourceOffset = offset);
        },
        onClose: () => Navigator.pop(context),
      ),
    );
  }

  void _addBookmark() {
    final bookId = widget.bookId;
    final chapter = _resolveChapter(_currentChapterIndex);
    if (bookId == null || chapter == null) return;
    ref
        .read(bookmarkStoreProvider)
        .addBookmark(
          bookId: bookId,
          chapterIndex: _currentChapterIndex,
          chapterTitle: chapter.displayTitle,
          startChar: _visibleTextOffset,
        );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context)!.bookmarkAdded)),
    );
  }
}
