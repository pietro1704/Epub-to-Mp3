part of 'instant_reader_view.dart';

/// Sentence highlight and chapter follow: binds the reader to the narration's live sentence
/// and keeps the page on the chapter being played until the reader leaves it.
extension _InstantReaderFollow on _InstantReaderViewState {
  /// A highlight change rebuilds the reader; the split is O(chapter), so it is kept per chapter.
  List<SentenceSpan> _sentenceSpans(FulltextChapter chapter) {
    if (!identical(_spansChapter, chapter)) {
      _spansChapter = chapter;
      _spans = chapter.splitSentences();
    }
    return _spans;
  }

  void _bindMeasuredPlayback(FulltextChapter chapter) {
    final identity = (
      widget.bookId,
      chapter.index,
      chapter.text,
      widget.player,
    );
    if (identity == _measuredIdentity) return;
    _measuredIdentity = identity;
    // Writes the offset the user stopped at, still waiting for its debounce.
    unawaited(_positionSaver?.dispose());
    _measuredBinding?.dispose();
    _measuredSubscription?.cancel();
    _anchorSubscription?.cancel();
    _measuredRange = null;
    _anchoredSentenceId = null;
    final player = widget.player;
    if (player == null) return;
    final binding = MeasuredPlaybackBinding(
      player: player,
      bookId: widget.bookId ?? '',
      // The audio queue names chapters by their place in the book.
      chapterIndex: widget.fulltext.chapters.indexOf(chapter),
      source: chapter.text,
    );
    _measuredBinding = binding;
    _measuredSubscription = binding.changes.listen((range) {
      if (mounted) _update(() => _measuredRange = range);
    });
    _anchorSubscription = binding.anchoredOffsets.listen((offset) {
      if (!mounted) return;
      final id = offset == null
          ? null
          : sentenceIdAtSourceOffset(chapter, _sentenceSpans(chapter), offset);
      if (id != _anchoredSentenceId) _update(() => _anchoredSentenceId = id);
    });
    binding.update(player.positionSeconds);
  }

  void _wireSentenceSync() {
    final player = widget.player;
    final id = widget.bookId;
    if (player == null || id == null) return;
    // Initial coordinator + position subscription. The build() pass
    // below ref.watches `syncEngineProvider(id)` and rebinds the
    // coordinator + re-attaches the sentence stream whenever the
    // engine instance changes (e.g. settings.wpm edited mid-playback).
    final engine = ref.read(syncEngineProvider(id));
    _sentenceSync = SentenceSyncCoordinator(engine);
    _positionSub = player.position.listen((pos) {
      if (!mounted) return;
      final seconds = pos.inMilliseconds / 1000.0;
      _followPlayingChapter();
      // A new queue changes no widget state, so nothing else would load it.
      _loadSentenceSync();
      _sentenceSync?.updatePosition(seconds);
      if (player.isPlaying) {
        _heldSeconds = seconds;
      } else if (!_sentenceReleased && (seconds - _heldSeconds).abs() > 0.25) {
        _update(() => _sentenceReleased = true);
      }
    });
    _playingSub = player.playing.listen((playing) {
      if (!mounted || !playing) return;
      _followPlayingChapter();
      _heldSeconds = player.positionSeconds;
      if (_sentenceReleased) _update(() => _sentenceReleased = false);
    });
    // A new queue can start on another chapter without a position tick.
    _indexSub = player.currentIndex.listen((_) => _followPlayingChapter());
    _attachSentenceStream(engine);
  }

  void _loadSentenceSync() {
    _sentenceSync?.loadIfChanged(
      fulltext: widget.fulltext,
      playableChapters: widget.player?.chapters ?? const [],
      playableIndex: widget.player?.currentIndexValue ?? -1,
    );
  }

  void _followPlayingChapter() {
    final player = widget.player;
    if (!mounted ||
        player == null ||
        !player.isPlaying ||
        player.currentBookId != widget.bookId ||
        !ref.read(settingsProvider).readerAutoScroll) {
      return;
    }
    final index = player.currentIndexValue;
    if (index == null) return;
    final queue = player.chapterIndexForPlayerIndex(index);
    if (queue < 0 || queue >= player.chapters.length) return;
    // The audio queue names chapters by their place in the book.
    final playing = player.chapters[queue].index;
    if (playing < 0 || playing >= widget.fulltext.chapters.length) return;
    // The reader opened another chapter by hand: following waits to be asked.
    if (_followedChapter != null && _currentChapterIndex != _followedChapter) {
      _publishLeftPlayingChapter(playing != _currentChapterIndex);
      if (playing != _currentChapterIndex) return;
      _followedChapter = playing;
    }
    _publishLeftPlayingChapter(false);
    if (playing == _followedChapter) return;
    _followedChapter = playing;
    if (playing == _currentChapterIndex) return;
    _update(() {
      _currentChapterIndex = playing;
      _requestedSourceOffset = null;
      _visibleTextOffset = 0;
    });
    _savePosition();
  }

  void _publishLeftPlayingChapter(bool left) {
    final away = ref.read(readerLeftPlayingChapterProvider.notifier);
    if (away.state != left) away.state = left;
  }

  /// Back to following: the narrated chapter, even with following switched off.
  void _resumeFollowing() {
    _followedChapter = null;
    _publishLeftPlayingChapter(false);
    final player = widget.player;
    final index = player?.currentIndexValue;
    if (player == null ||
        index == null ||
        player.currentBookId != widget.bookId) {
      return;
    }
    final queue = player.chapterIndexForPlayerIndex(index);
    if (queue < 0 || queue >= player.chapters.length) return;
    final playing = player.chapters[queue].index;
    if (playing == _currentChapterIndex ||
        playing < 0 ||
        playing >= widget.fulltext.chapters.length) {
      return;
    }
    _followedChapter = playing;
    _update(() {
      _currentChapterIndex = playing;
      _requestedSourceOffset = null;
      _visibleTextOffset = 0;
    });
    _savePosition();
  }

  void _attachSentenceStream(SyncEngine engine) {
    _sentenceSub?.cancel();
    _sentenceSub = engine.currentSentence.listen((id) {
      if (!mounted) return;
      if (id != _liveSentenceId) {
        _update(() => _liveSentenceId = id);
      }
    });
  }
}
