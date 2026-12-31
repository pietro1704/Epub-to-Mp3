part of '../library/book_open_screen.dart';

/// Where listening resumes: on a cold open, at the saved place once its chapter is queued,
/// and the chapter the player reaches as it moves on.
extension _BookPlaybackResume on BookPlaybackSession {
  /// Cold launch with the book stopped mid-way: play on from the saved place when the setting
  /// is on and converter-core agrees (never started, finished and other audio stay paused).
  /// The play path seeks to the saved place before it plays.
  Future<void> _autoResumeOnOpen() async {
    final fulltext = _fulltext;
    if (!mounted || _isConverting || fulltext == null) return;
    final playable = [
      for (var i = 0; i < fulltext.chapters.length; i++)
        if (fulltext.chapters[i].text.trim().isNotEmpty) i,
    ];
    if (playable.isEmpty) return;
    final start = AutoStartOnOpen.shouldStart(
      enabled: ref.read(settingsProvider).resumePlaybackOnOpenStored,
      coldOpen: true,
      saved: ref.read(resumeStoreProvider).loadBookPosition(widget.bookId),
      firstChapterIndex: playable.first,
      lastChapterIndex: playable.last,
    );
    if (start) await _startConversion(fromSavedPlace: true);
  }

  void _startResumeListener(AudioPlayerInterface player) {
    _positionSub?.cancel();
    _positionSub = null;
    _chapterIndexSub?.cancel();
    _chapterIndexSub = player.currentIndex
        .where((index) => index != null)
        .map((index) => _sourceChapterIndexForPlayerIndex(player, index!))
        .distinct()
        .listen((chapter) {
          // The decoder can report its old item while we append a new one.
          // Keep the explicitly requested conversion inside the window, and
          // ignore the items a queue rebuild lands on before it starts.
          if (_chapterPreparation.target == null && !_playbackStartup.pending) {
            _publishPlaybackWindow(chapter);
          }
        });
    _positionSub = player.position.listen((_) {
      final index = player.currentIndexValue;
      if (index == null || player.durationSeconds <= 0) return;
      final chapter = _sourceChapterIndexForPlayerIndex(player, index);
      if (!_playableChapters.any(
        (entry) => entry.index == chapter && entry.status == 'completed',
      )) {
        return;
      }
      _activeConversionService?.playbackFeedback(
        chapterIndex: chapter,
        remainingSeconds: (player.durationSeconds - player.positionSeconds)
            .clamp(0, double.infinity),
        playbackRate: player.speed,
      );
    });
  }

  int _sourceChapterIndexForPlayerIndex(
    AudioPlayerInterface player,
    int playerIndex,
  ) {
    final queueIndex = player.chapterIndexForPlayerIndex(playerIndex);
    if (queueIndex < 0 || queueIndex >= player.chapters.length) {
      return queueIndex;
    }
    return player.chapters[queueIndex].index;
  }

  Future<void> _restoreResumePosition(AudioPlayerInterface player) async {
    if (_resumeGuard.hasRestored) return;
    final resume = ref.read(resumeStoreProvider);
    final saved = resume.loadBookPosition(widget.bookId);
    if (saved == null) {
      return;
    }

    final router = ResumePositionRouter(
      playableChapters: List.of(_playableChapters),
    );
    // The guard latches: returns the queue index exactly once, when
    // the saved chapter has finally landed in the playable queue.
    // Subsequent calls (later SSE batches) return null so we never
    // jump the player backwards if the user already pressed play.
    final target = _resumeGuard.resolve(
      () => router.restoreTarget(
        saved: saved,
        savedTextOffset: resume.loadBookTextOffset(widget.bookId),
      ),
    );
    if (target == null) return;
    await player.seek(
      Duration(milliseconds: (target.positionSeconds * 1000).round()),
      index: target.queueIndex,
    );
  }
}
