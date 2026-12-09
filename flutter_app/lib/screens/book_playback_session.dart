part of 'book_open_screen.dart';

mixin BookPlaybackSession on ConsumerState<BookOpenScreen>, BookContentSession {
  // Local conversion state
  bool _isConverting = false;
  bool _speedFollowsReadingPreferences = false;
  final List<ChapterProgress> _playableChapters = [];
  LocalConversionJob? _localJob;
  ResumeRestorationGuard _resumeGuard = ResumeRestorationGuard();
  StreamSubscription<int?>? _chapterIndexSub;
  StreamSubscription<Duration>? _positionSub;
  Timer? _resumeSaveTimer;
  Future<void> Function()? _playbackRequest;
  StreamController<int> _playbackWindowChanges =
      StreamController<int>.broadcast();
  Future<void>? _localPlaybackConversion;
  int _localConversionGeneration = 0;
  int? _requestedPlaybackChapterIndex;
  ReaderListeningPosition? _readerListeningPosition;
  // Start of the conversion now running; the reader clears its own position while listening.
  ReaderListeningPosition? _activeListeningStart;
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
    if (start) await _startConversion();
  }

  Future<void> _startConversion() async {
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
                ? shown?.chapterIndex ??
                      ref
                          .read(sharedPrefsProvider)
                          .getInt('readPos_ch_${widget.bookId}') ??
                      savedChapter ??
                      0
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
    final page = PdfPageStore(
      ref.read(sharedPrefsProvider),
    ).savedPage(widget.bookId);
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
                await player.seek(Duration.zero, index: queueIndex);
              }
              if (!_isCurrentConversion(generation) ||
                  !_playbackStartup.accepts(generation)) {
                return;
              }
              _startResumeListener(player);
              unawaited(
                player.play().catchError((Object error) {
                  if (_isCurrentConversion(generation)) {
                    _showConversionError(error);
                  }
                }),
              );
              ref.read(playbackCoordinatorProvider).firstAudioReady();
              if (mounted) setState(() => _isConverting = false);
            },
          )
          .catchError((Object error) {
            if (_isCurrentConversion(generation)) _showConversionError(error);
          }),
    );
  }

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

  void _chapterQueueUpdated() =>
      _chapterPreparation.queueUpdated(_playableChapters);

  void _finishChapterPreparation(bool ready) =>
      _chapterPreparation.finish(ready);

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
          // Keep the explicitly requested conversion inside the window.
          if (_chapterPreparation.target == null) {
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
    _resumeSaveTimer?.cancel();
    _resumeSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveResumePosition(player);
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

  void _saveResumePosition(AudioPlayerInterface player) {
    if (!mounted) return;
    final resume = ref.read(resumeStoreProvider);
    final playerIdx = player.currentIndexValue;
    if (playerIdx == null || !player.isPlaying) return;
    final router = ResumePositionRouter(
      playableChapters: List.of(_playableChapters),
    );
    final epubIdx = router.saveValueForPlayerIndex(playerIdx);
    if (epubIdx == null) return;
    resume.saveBookPosition(widget.bookId, epubIdx, player.positionSeconds);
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
    final queueIdx = _resumeGuard.targetForSavedValue(saved.chapter, router);
    if (queueIdx == null) return;
    await player.seek(
      Duration(milliseconds: (saved.seconds * 1000).round()),
      index: queueIdx,
    );
  }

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
    _platformVoiceSession.end();
    final service = _activeConversionService;
    _activeConversionService = null;
    _chapterIndexSub?.cancel();
    _chapterIndexSub = null;
    _positionSub?.cancel();
    _positionSub = null;
    _resumeSaveTimer?.cancel();
    _isConverting = false;
    _localConversionGeneration++;
    _localPlaybackConversion = null;
    _requestedPlaybackChapterIndex = null;
    _readerListeningPosition = null;
    _activeListeningStart = null;
    _readerStartGeneration = null;
    _closePlaybackWindowChanges(recreate: true);

    _playableChapters.clear();
    _resumeGuard = ResumeRestorationGuard();

    if (nextBookId != null) {
      final cleared = ref.read(playbackCoordinatorProvider).selectBook(nextBookId);
      unawaited(service == null ? cleared : cleared.whenComplete(service.cancel));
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
        player.currentBookId == widget.bookId &&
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

  void _publishPlaybackWindow(int chapterIndex) {
    if (chapterIndex < 0 || _requestedPlaybackChapterIndex == chapterIndex) {
      return;
    }
    _requestedPlaybackChapterIndex = chapterIndex;
    if (!_playbackWindowChanges.isClosed) {
      _playbackWindowChanges.add(chapterIndex);
    }
  }

  /// Chapter changes from now on, preceded by one chosen while the job for
  /// [initial] was still starting: nobody was listening when it was published.
  Stream<int> _playbackWindowChangesSince(int initial) {
    final changes = _playbackWindowChanges.stream;
    return Stream<int>.multi((controller) {
      final subscription = changes.listen(controller.add, onDone: controller.close);
      final latest = _requestedPlaybackChapterIndex;
      if (latest != null && latest != initial) controller.add(latest);
      controller.onCancel = subscription.cancel;
    });
  }

  void _closePlaybackWindowChanges({bool recreate = false}) {
    final stream = _playbackWindowChanges;
    _playbackWindowChanges = StreamController<int>.broadcast();
    unawaited(stream.close());
    if (!recreate) _playbackWindowChanges.close();
  }

  Future<void> _runLocalPlaybackConversion({
    required int playbackChapterIndex,
    required int generation,
    ReaderListeningPosition? readerPosition,
    bool explicitNarration = false,
  });
}
