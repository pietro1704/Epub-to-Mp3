part of '../library/book_open_screen.dart';

mixin BookPlaybackSession on ConsumerState<BookOpenScreen>, BookContentSession {
  // Local conversion state
  bool _isConverting = false;
  bool _speedFollowsReadingPreferences = false;
  final List<ChapterProgress> _playableChapters = [];
  LocalConversionJob? _localJob;
  ResumeRestorationGuard _resumeGuard = ResumeRestorationGuard();
  StreamSubscription<int?>? _chapterIndexSub;
  StreamSubscription<Duration>? _positionSub;
  Future<void> Function()? _playbackRequest;
  Future<void>? _localPlaybackConversion;
  int _localConversionGeneration = 0;
  final _playbackWindow = PlaybackWindowPublisher();
  ReaderListeningPosition? _readerListeningPosition;
  // Start of the conversion now running; the reader clears its own position while listening.
  ReaderListeningPosition? _activeListeningStart;

  /// Where a finished chapter file is played from when it already covers the chosen place.
  Duration? _reusedChapterSeek;
  int? _readerStartGeneration;
  final PlaybackFirstResourcePolicy _resourcePolicy =
      PlaybackFirstResourcePolicy();
  StreamSubscription<dynamic>? _platformVoiceSubscription;
  final _platformVoiceSession = PlatformVoiceNoticeSession();
  final _playbackStartup = ReaderPlaybackStartup();
  RustPlaybackConversionService? _activeConversionService;
  AudioPlayerInterface? _boundPlayer;
  final _chapterPreparation = ChapterPreparation();

  void _showConversionError(Object error) {
    if (!mounted) return;
    if (isInsufficientStorageError(error)) {
      unawaited(showInsufficientStorageAlert(context));
      return;
    }
    final message = localizedConversionFailure(
      AppLocalizations.of(context)!,
      error,
    );
    // A job that merely stopped (cancelled or replaced) reports nothing.
    if (message == null) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// [fromSavedPlace]: the automatic start on a cold open, which resumes the saved
  /// listening chapter rather than the chapter the reader last displayed.
  Future<void> _startConversion({bool fromSavedPlace = false}) async {
    debugPrint(
      'BookOpenScreen: start conversion requested for ${widget.bookId}',
    );
    // The PDF viewer opens directly from the file. Load the narration text
    // on the first Play, using the same cache and parser as the EPUB reader.
    if (_fulltext == null && _isPdfBook) {
      if (_isConverting) return;
      final generation = _localConversionGeneration;
      setState(() => _isConverting = true);
      await _load();
      if (!mounted || !_isCurrentConversion(generation)) return;
      if (_fulltext?.chapters.isNotEmpty != true) {
        _showConversionError(
          _errorMessage ?? AppLocalizations.of(context)!.errorNoReadableText,
        );
        setState(() => _isConverting = false);
        return;
      }
    }
    final ft = _fulltext;
    if (ft == null || ft.chapters.isEmpty) return;
    if (mounted) setState(() => _isConverting = true);

    // The viewer reports no page until it has the narration text, however that text was
    // parsed. Not stored: a later Play must read the page shown then.
    var shown = _readerListeningPosition;
    if (shown == null && _isPdfBook) {
      final generation = _localConversionGeneration;
      shown = await _pdfPagePosition();
      if (!mounted || !_isCurrentConversion(generation)) return;
    }

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.windows)) {
      final player = ref.read(globalAudioPlayerProvider);
      final savedChapter = ref
          .read(resumeStoreProvider)
          .loadBookPosition(widget.bookId)
          ?.chapter;
      final readerPosition =
          ref.read(embeddedConverterProvider) is PositionedChapterConverter
          ? shown
          : null;
      await _startLocalConversion(
        readerPosition: readerPosition,
        playbackChapterIndex:
            readerPosition?.chapterIndex ??
            (_playableChapters.isEmpty || player.currentIndexValue == null
                // A converter that cannot start inside a chapter (Android) still starts at the
                // chapter the reader shows (its last published position, else the chapter it
                // last displayed); the saved listening only applies without a reader.
                ? playbackStartChapter(
                    shown: shown?.chapterIndex,
                    lastDisplayed: ref
                        .read(sharedPrefsProvider)
                        .getInt('readPos_ch_${widget.bookId}'),
                    saved: savedChapter,
                    fromSavedPlace: fromSavedPlace,
                  )
                : _sourceChapterIndexForPlayerIndex(
                    player,
                    player.currentIndexValue!,
                  )),
      );
      return;
    }
    // Platforms without a registered Rust adapter cannot convert locally.
    _showConversionError(
      EmbeddedConverterUnavailable(
        'No local Rust audio adapter is registered for this platform.',
      ),
    );
    if (mounted) setState(() => _isConverting = false);
  }

  /// Where the page the PDF viewer shows starts in the narration; null when it
  /// cannot be placed.
  Future<ReaderListeningPosition?> _pdfPagePosition() async {
    final page = PdfPageStore(ref.read(sharedPrefsProvider))
        .savedPage(widget.bookId);
    if (page == null) return null;
    try {
      final book = ref
          .read(libraryStoreProvider)
          .books
          .firstWhere((book) => book.id == widget.bookId);
      final map = await loadPdfReadingAudioMap(
        readBook: () async => _fulltext,
        readPageTexts: () async => withOcrPageTexts(
          book.filePath,
          await ref.read(pdfPageTextsProvider)(book.filePath),
        ),
      );
      final here = map?.playbackAnchor(page - 1);
      return here == null
          ? null
          : ReaderListeningPosition(here.chapterPosition, here.scalarOffset);
    } on Object catch (error) {
      debugPrint('BookOpenScreen: PDF page not placed: $error');
      return null;
    }
  }

  /// "Play from here": listening restarts at the chosen position, replacing a
  /// job that is already running, exactly like a Play press from the reader.
  /// Converts the whole book without starting playback (contents menu).
  Future<void> _downloadAllAudio() =>
      _startLocalConversion(playbackChapterIndex: 0, prepareOnly: true);

  Future<void> _cancelAudioDownloads() async {
    await _activeConversionService?.cancel();
  }

  /// Converts again from the first chapter that failed, without playing.
  Future<void> _retryFailedAudio(int chapterIndex) => _startLocalConversion(
    playbackChapterIndex: chapterIndex,
    prepareOnly: true,
  );

  /// Deletes one chapter's kept audio; the chapter offers Download again.
  Future<void> _removeChapterAudio(int chapterIndex) => ref
      .read(bookDerivedDataRemoverProvider)
      .removeChapterAudio(widget.bookId, chapterIndex);

  Future<void> _listenFrom(ReaderListeningPosition position) async {
    _readerListeningPosition = position;
    await _startConversion();
  }

  /// A new narration model applies immediately while listening: a fresh job
  /// starts at the reader's current position and captures the saved model.
  /// Idle readers only persist the choice; the next listen uses it.
  /// A narration setting changed in Settings while this book is being listened to: the audio
  /// still to come is made again with it, from where the listener is.
  Future<void> _narrationSettingsChanged() => _narrationModelChanged(
    ref.read(settingsProvider).ttsPreferences.primary,
    null,
  );

  Future<void> _narrationModelChanged(
    TtsSelection selection,
    ReaderListeningPosition? sentence,
  ) async {
    final player = ref.read(globalAudioPlayerProvider);
    final playerIndex = player.currentIndexValue;
    final position = narrationSwitchRestartPosition(
      sentence: sentence,
      position: _readerListeningPosition ?? _activeListeningStart,
      playingChapter: player.isPlaying && playerIndex != null
          ? _sourceChapterIndexForPlayerIndex(player, playerIndex)
          : null,
      listening: player.isPlaying || _isConverting,
      supportsPositionedStart:
          ref.read(embeddedConverterProvider) is PositionedChapterConverter,
    );
    debugPrint(
      'BookOpenScreen: narration switch playing=${player.isPlaying} '
      'converting=$_isConverting sentence=${sentence?.chapterIndex}:${sentence?.textOffset} readerPosition=${_readerListeningPosition?.chapterIndex}:'
      '${_readerListeningPosition?.textOffset} restart=${position?.chapterIndex}:${position?.textOffset}',
    );
    if (!mounted || position == null) return;
    await _startLocalConversion(
      readerPosition: position,
      playbackChapterIndex: position.chapterIndex,
      // The voice just picked is the book's own: the plan applies it (source book_voice), so the
      // language resolver is not bypassed and the new job still gets the book voice.
    );
  }

  Future<void> _startLocalConversion({
    required int playbackChapterIndex,
    ReaderListeningPosition? readerPosition,
    bool prepareOnly = false,
    bool explicitNarration = false,
  }) async {
    if (!prepareOnly) _finishChapterPreparation(false);
    final existing = _localPlaybackConversion;
    if (existing != null && readerPosition == null) {
      if (!prepareOnly) {
        _playbackStartup.request(
          _localConversionGeneration,
          playbackChapterIndex,
        );
      }
      _publishPlaybackWindow(playbackChapterIndex);
      return existing;
    }
    // Listening from a chosen place: the audio queued before it must not play while that place
    // is being synthesized, and the player shows loading so the listener can still pause. Before the running job is
    // stopped, which takes seconds on a device.
    final listening = readerPosition != null && !prepareOnly;
    final player = listening ? ref.read(globalAudioPlayerProvider) : null;
    if (player != null) {
      // Not awaited: the player stops wanting playback at once, and no gap opens in which
      // a book switch could slip between this request and its job.
      unawaited(player.pause());
      player.setPreparingPlayback(true);
    }
    if (existing != null) {
      ++_localConversionGeneration;
      await _activeConversionService?.cancel();
      await existing;
      if (!mounted) return;
      _localPlaybackConversion = null;
    }
    _publishPlaybackWindow(playbackChapterIndex);
    final generation = ++_localConversionGeneration;
    if (readerPosition != null) _activeListeningStart = readerPosition;
    _readerStartGeneration = readerPosition == null ? null : generation;
    if (readerPosition != null) {
      _playableChapters.clear();
      _resumeGuard = ResumeRestorationGuard();
    }
    if (!prepareOnly) {
      _playbackStartup.request(generation, playbackChapterIndex);
    }
    final future =
        _runLocalPlaybackConversion(
          playbackChapterIndex: playbackChapterIndex,
          generation: generation,
          readerPosition: readerPosition,
          explicitNarration: explicitNarration,
        ).whenComplete(() {
          if (generation == _localConversionGeneration) {
            _localPlaybackConversion = null;
            player?.setPreparingPlayback(false);
          }
        });
    _localPlaybackConversion = future;
    return future;
  }

  bool _isCurrentConversion(int generation) =>
      mounted && generation == _localConversionGeneration;

  void _scheduleRequestedPlayback(AudioPlayerInterface player, int generation) {
    if (!_isCurrentConversion(generation)) return;
    unawaited(
      _playbackStartup
          .startWhenReady(
            generation,
            _playableChapters.map((chapter) => chapter.index).toList(),
            (queueIndex) async {
              if (_readerStartGeneration != generation) {
                await _restoreResumePosition(player);
              }
              if (!_isCurrentConversion(generation) ||
                  !_playbackStartup.accepts(generation)) {
                return;
              }
              if (!_resumeGuard.hasRestored) {
                await player.seek(
                  _reusedChapterSeek ?? Duration.zero,
                  index: queueIndex,
                );
              }
              if (!_isCurrentConversion(generation) ||
                  !_playbackStartup.accepts(generation)) {
                return;
              }
              _startResumeListener(player);
              // A pause pressed while loading stands: the audio is ready at the chosen place.
              final paused = player.preparationCancelled;
              player.setPreparingPlayback(false);
              if (!paused) {
                unawaited(
                  player.play().catchError((Object error) {
                    if (_isCurrentConversion(generation)) {
                      _showConversionError(error);
                    }
                  }),
                );
              }
              ref.read(playbackCoordinatorProvider).firstAudioReady();
              if (mounted) setState(() => _isConverting = false);
            },
          )
          .catchError((Object error) {
            if (_isCurrentConversion(generation)) _showConversionError(error);
          }),
    );
  }

  void _chapterQueueUpdated() =>
      _chapterPreparation.queueUpdated(_playableChapters);

  void _finishChapterPreparation(bool ready) =>
      _chapterPreparation.finish(ready);

  void _markBookOffline() {
    final library = ref.read(libraryStoreProvider);
    final idx = library.books.indexWhere((b) => b.id == widget.bookId);
    if (idx < 0) return;
    final book = library.books[idx];
    if (!book.cachedOffline) {
      book.cachedOffline = true;
      library.update(book);
    }
  }

  void _cancelConversion({String? nextBookId}) {
    _finishChapterPreparation(false);
    _playbackStartup.invalidate();
    _boundPlayer?.setPreparingPlayback(false);
    _platformVoiceSession.end();
    final service = _activeConversionService;
    _activeConversionService = null;
    _chapterIndexSub?.cancel();
    _chapterIndexSub = null;
    _positionSub?.cancel();
    _positionSub = null;
    _isConverting = false;
    _localConversionGeneration++;
    _localPlaybackConversion = null;
    _playbackWindow.requestedChapterIndex = null;
    _readerListeningPosition = null;
    _activeListeningStart = null;
    _readerStartGeneration = null;
    _closePlaybackWindowChanges(recreate: true);

    _playableChapters.clear();
    _resumeGuard = ResumeRestorationGuard();

    if (nextBookId != null) {
      final cleared = ref
          .read(playbackCoordinatorProvider)
          .selectBook(nextBookId);
      unawaited(
        service == null ? cleared : cleared.whenComplete(service.cancel),
      );
    } else if (service != null) {
      unawaited(service.cancel());
    }
  }

  void _stopPlaybackOnDispose() {
    final service = _activeConversionService;
    _activeConversionService = null;
    final player = _boundPlayer;
    _boundPlayer = null;
    if (player != null &&
        player.holdsBook(widget.bookId) &&
        player.hasQueuedAudio) {
      unawaited(() async {
        try {
          await player.pause();
          player.clearSegmentState();
          await player.setQueue(const []);
        } catch (_) {
          // Player may already be disposed during teardown.
        } finally {
          if (service != null) await service.cancel();
        }
      }());
    } else if (service != null) {
      unawaited(service.cancel());
    }
  }

  void _publishPlaybackWindow(int chapterIndex) =>
      _playbackWindow.publish(chapterIndex);

  /// Chapter changes from now on, preceded by one chosen while the job for
  /// [initial] was still starting: nobody was listening when it was published.
  Stream<int> _playbackWindowChangesSince(int initial) =>
      _playbackWindow.changesSince(initial);

  void _closePlaybackWindowChanges({bool recreate = false}) =>
      _playbackWindow.close(recreate: recreate);

  Future<void> _runLocalPlaybackConversion({
    required int playbackChapterIndex,
    required int generation,
    ReaderListeningPosition? readerPosition,
    bool explicitNarration = false,
  });
}
