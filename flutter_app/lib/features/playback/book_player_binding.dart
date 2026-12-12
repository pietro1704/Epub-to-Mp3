part of '../../screens/book_open_screen.dart';

/// Binds the shared audio player to this book: source chapters, on-demand chapter
/// preparation, narration speed, skips past the converted audio and cover art.
extension _BookPlayerBinding on BookPlaybackSession {
  void _setCoverOnPlayer(AudioPlayerInterface player) {
    _boundPlayer = player;
    player.currentBookId = widget.bookId;
    final source = _fulltext?.chapters ?? const [];
    player.sourceChapterIndices = [
      for (var index = 0; index < source.length; index++)
        if (source[index].text.trim().isNotEmpty) index,
    ];
    player.onPrepareSourceChapter = (target, {required seekable}) {
      if (!mounted || player.currentBookId != widget.bookId) {
        return Future.value(false);
      }
      _playbackStartup.invalidate();
      final ready = _chapterPreparation.start(target, seekable: seekable);
      unawaited(
        _startLocalConversion(
          playbackChapterIndex: target,
          prepareOnly: true,
        ).whenComplete(() {
          if (_chapterPreparation.target == target) {
            _chapterPreparation.finish(false);
          }
        }),
      );
      return ready;
    };
    // This book's own narration speed (Reading preferences) applies while it plays.
    unawaited(
      player.setSpeed(
        ref.read(readerSettingsProvider(widget.bookId)).audioRate,
      ),
    );
    if (!_speedFollowsReadingPreferences) {
      _speedFollowsReadingPreferences = true;
      ref.listenManual(
        readerSettingsProvider(widget.bookId)
            .select((settings) => settings.audioRate),
        (_, rate) {
          if (player.currentBookId == widget.bookId) {
            unawaited(player.setSpeed(rate));
          }
        },
      );
    }
    player.onSkipOutsideCache = (sourceChapter, target) async {
      final chapters = _fulltext?.chapters;
      if (!mounted ||
          player.currentBookId != widget.bookId ||
          chapters == null ||
          sourceChapter < 0 ||
          sourceChapter >= chapters.length ||
          ref.read(embeddedConverterProvider) is! PositionedChapterConverter) {
        return false;
      }
      final start = _activeListeningStart;
      final restart = skipRestartPosition(
        chapter: chapters[sourceChapter],
        position: sourceChapter,
        startSourceOffset: start != null && start.chapterIndex == sourceChapter
            ? start.textOffset
            : 0,
        targetSeconds: target.inMilliseconds / 1000,
      );
      if (restart == null) return false;
      debugPrint(
        'BookOpenScreen: skip outside the audio that exists -> restart '
        '${restart.chapterIndex}:${restart.textOffset} (target ${target.inSeconds}s)',
      );
      unawaited(
        _startLocalConversion(
          readerPosition: restart,
          playbackChapterIndex: restart.chapterIndex,
          explicitNarration: true,
        ),
      );
      return true;
    };
    final library = ref.read(libraryStoreProvider);
    final idx = library.books.indexWhere((b) => b.id == widget.bookId);
    if (idx < 0) return;
    final book = library.books[idx];
    if (book.coverBase64 != null && player.coverArtData == null) {
      try {
        player.coverArtData = base64Decode(book.coverBase64!);
      } catch (error) {
        debugPrint('BookOpenScreen: ignoring unreadable cover art: $error');
      }
    }
  }
}
