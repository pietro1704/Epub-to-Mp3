part of '../library/book_open_screen.dart';

mixin BookLocalPlaybackExecution
    on ConsumerState<BookOpenScreen>, BookContentSession, BookPlaybackSession {
  @override
  Future<void> _runLocalPlaybackConversion({
    required int playbackChapterIndex,
    required int generation,
    ReaderListeningPosition? readerPosition,
    bool explicitNarration = false,
  }) async {
    final ft = _fulltext!;
    final conversionChapters = <FulltextChapter>[
      for (var index = 0; index < ft.chapters.length; index++)
        if (ft.chapters[index].text.trim().isNotEmpty)
          FulltextChapter(
            index: index,
            name: ft.chapters[index].name,
            text: ft.chapters[index].text,
          ),
    ];
    debugPrint(
      'BookOpenScreen: local conversion entered chapters=${ft.chapters.length}',
    );
    final coordinator = ConversionJobCoordinator(
      LocalConversionJobStore(ref.read(sharedPrefsProvider)),
    );
    final jobId = readerPosition == null
        ? 'local-${widget.bookId}'
        : 'listen-${widget.bookId}-$generation-${DateTime.now().microsecondsSinceEpoch}';
    try {
      final library = ref.read(libraryStoreProvider);
      final book = library.books
          .where((b) => b.id == widget.bookId)
          .firstOrNull;
      if (book == null) throw StateError('Book is no longer in the library');
      debugPrint('BookOpenScreen: local book resolved path=${book.filePath}');
      final inputPath = await library.ensureSupportedBookPath(book);
      final docsDir = await getApplicationDocumentsDirectory();
      if (!_isCurrentConversion(generation)) return;
      final outputBase = '${docsDir.path}/audiobooks/${widget.bookId}';
      final outDir = Directory(
        readerPosition == null ? outputBase : '$outputBase/$jobId',
      );
      if (!await outDir.exists()) await outDir.create(recursive: true);
      if (!_isCurrentConversion(generation)) return;
      debugPrint('BookOpenScreen: local output ready path=${outDir.path}');

      final player = ref.read(globalAudioPlayerProvider);
      _setCoverOnPlayer(player);

      final existingJob = await coordinator.store.load(widget.bookId, jobId);
      if (!_isCurrentConversion(generation)) return;
      final settings = ref.read(settingsProvider);
      var ttsSnapshot = settings.ttsPreferences;
      final converter = ref.read(embeddedConverterProvider);
      final isNewJob =
          existingJob == null ||
          existingJob.status == LocalConversionJobStatus.cancelled ||
          existingJob.needsFreshVoiceSnapshot;
      if (isNewJob) {
        final configured = settings.configuredTtsPreferences;
        if (converter is ListeningScheduleFactory) {
          final androidTransport = converter is AndroidEmbeddedConverter;
          final result = await resolveNewJobNarration(
            current: ttsSnapshot,
            configured: configured,
            loadCatalog: () => androidTransport
                ? ref.read(ttsCatalogProvider.future)
                : converter.ttsModels().then(TtsCatalog.decode),
            resolve: (base, androidApi) => _resolveNarration(
              converter,
              inputPath,
              base,
              androidApi: androidApi,
              explicit: explicitNarration,
            ),
            warnMissing: (base, androidApi) => unawaited(
              _warnAboutMissingLanguageModels(
                converter,
                inputPath,
                base,
                androidApi: androidApi,
              ),
            ),
            isCurrent: () => _isCurrentConversion(generation),
          );
          if (result.stale) return;
          final missing = result.missing;
          if (missing != null) {
            await _offerModelsFor(missing, generation);
            return;
          }
          ttsSnapshot = result.snapshot!;
        }
      }
      final ttsSupport = await getApplicationSupportDirectory();
      if (!_isCurrentConversion(generation)) return;
      final corrections = ref.read(bookLanguageCorrectionsProvider);
      // The book's own punctuation choices (reading menu) reach every job: new, running
      // or resumed.
      final bookPunctuation = BookPunctuation(ref.read(sharedPrefsProvider));
      final requestedOptionsJson = bookPunctuation.applying(
        corrections.applying(
          ttsSnapshot.optionsJson(modelsRoot: '${ttsSupport.path}/tts-models'),
          bookId: widget.bookId,
        ),
        bookId: widget.bookId,
      );
      late LocalConversionJob job;
      if (isNewJob) {
        job = await coordinator.createJob(
          bookId: widget.bookId,
          jobId: jobId,
          conversionOptionsJson: requestedOptionsJson,
          // Preserve each chapter's source position so resume data and Rust's
          // positional chapter selector stay on the same EPUB axis.
          chapters: [
            for (final chapter in conversionChapters)
              LocalConversionChapterSpec(chapter.index, chapter.name ?? ''),
          ],
        );
        // "Download whole book", "Play from here" and voice switches keep the chapters already
        // converted with the same voice instead of synthesizing them again.
        job = await adoptEarlierAudio(
          coordinator,
          job,
          await LocalConversionJobStore(ref.read(sharedPrefsProvider))
              .loadHistory(),
        );
      } else {
        job = await coordinator.reconcileChapters(
          existingJob,
          conversionChapters
              .map(
                (chapter) => LocalConversionChapterSpec(
                  chapter.index,
                  chapter.name ?? '',
                ),
              )
              .toList(),
        );
        // A language the user corrected since this job was created applies to
        // its remaining chapters too.
        final corrected = bookPunctuation.applying(
          corrections.applying(
            job.conversionOptionsJson ?? requestedOptionsJson,
            bookId: widget.bookId,
          ),
          bookId: widget.bookId,
        );
        job = await coordinator.applyOptions(job, corrected);
        job = await coordinator.watchdog(job);
        for (final chapter in job.chapters.where((c) => c.status == 'failed')) {
          job = await coordinator.retryChapter(job, chapter.index);
        }
      }
      for (final chapter in job.chapters.where((c) => c.status == 'running')) {
        job = await coordinator.retryChapter(job, chapter.index);
      }
      if (!_isCurrentConversion(generation)) return;
      _localJob = job;

      // Rebuild the queue from files already recorded as completed. A process
      // death therefore resumes at the first pending chapter, not chapter 0.
      final restoredAudioPaths = <String>{};
      final reusableChapters = <int>{};
      _reusedChapterSeek = null;
      for (final saved in job.chapters.where((c) => c.status == 'completed')) {
        final path = saved.outputPath;
        if (path == null || path.isEmpty || !await File(path).exists()) {
          continue;
        }
        if (!_isCurrentConversion(generation)) return;
        // Older jobs could contain repeated EPUB structural index 0 entries.
        // Never enqueue the same physical MP3 repeatedly after migration.
        if (!restoredAudioPaths.add(path)) continue;
        final source = conversionChapters
            .where((chapter) => chapter.index == saved.index)
            .firstOrNull;
        final requested = readerPosition;
        if (requested != null &&
            saved.index == requested.chapterIndex &&
            saved.textOffset != requested.textOffset &&
            source != null) {
          final seek = reusedChapterSeek(
            sentenceTiming: sharedSentenceTiming(),
            chapterIndex: saved.index,
            text: source.text,
            storedOffset: saved.textOffset,
            requestedOffset: requested.textOffset,
            audioPath: path,
          );
          // Audio that does not reach the chosen place would play other text first.
          if (seek == null) continue;
          reusableChapters.add(saved.index);
          _reusedChapterSeek = seek;
        }
        _playableChapters.add(
          ChapterProgress(
            index: saved.index,
            name: source?.name ?? saved.name,
            status: 'completed',
            downloadUrl: Uri.file(path).toString(),
            chars: source?.text.runes.length,
            progressRatio: 1.0,
            textOffset: saved.textOffset,
          ),
        );
      }
      _playableChapters.sort((a, b) => a.index.compareTo(b.index));
      debugPrint(
        'BookOpenScreen: completed queue restored count=${_playableChapters.length}',
      );
      // Listening from a chapter with no usable audio yet: a queue of only the
      // other chapters would announce one of them, so the old audio is dropped
      // and nothing is queued until the requested chapter streams.
      if (readerPosition != null &&
          player.hasQueuedAudio &&
          _playableChapters.isNotEmpty &&
          !_playableChapters.any(
            (chapter) => chapter.index == playbackChapterIndex,
          )) {
        final paused = player.preparationCancelled;
        await player.setQueue(const []);
        if (!_isCurrentConversion(generation)) return;
        // Clearing the queue ends the loading state; this request still loads.
        if (!paused) player.setPreparingPlayback(true);
      } else if (_playableChapters.isNotEmpty) {
        await player.setQueue(List.of(_playableChapters));
        if (!_isCurrentConversion(generation)) return;
        _chapterQueueUpdated();
        _scheduleRequestedPlayback(player, generation);
      }
      // Persist a checkpoint even when the process resumes an existing job.
      // This recreates a missing manifest before the next long chapter starts.
      final restoredManifestTemp = File('${outDir.path}/manifest.json.part');
      await restoredManifestTemp.writeAsString(
        jsonEncode(job.toJson()),
        flush: true,
      );
      await restoredManifestTemp.rename('${outDir.path}/manifest.json');
      if (!_isCurrentConversion(generation)) return;

      _platformVoiceSession.begin(inputPath);
      // Audio of the first chapter starts where the listening started inside it.
      int startOffsetOf(int chapter) =>
          chapter == playbackChapterIndex ? readerPosition?.textOffset ?? 0 : 0;
      final conversionService = RustPlaybackConversionService(
        converter: converter,
        coordinator: coordinator,
      );
      _activeConversionService = conversionService;
      job = await conversionService.convert(
        optionsJson: requestedOptionsJson,
        bookId: widget.bookId,
        jobId: jobId,
        inputPath: inputPath,
        chapters: conversionChapters,
        outputDirectory: outDir.path,
        initialChapterIndex: playbackChapterIndex,
        initialTextOffset: readerPosition?.textOffset ?? 0,
        reusableChapters: reusableChapters,
        playbackChapterChanges: _playbackWindowChangesSince(
          playbackChapterIndex,
        ),
        isActive: () => mounted && generation == _localConversionGeneration,
        onSecondaryUsed: (_) async {
          if (!_isCurrentConversion(generation)) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppLocalizations.of(context)!.ttsSecondaryUsedNotice,
              ),
            ),
          );
        },
        onUpdate: (updated) async {
          if (!_isCurrentConversion(generation)) return;
          setState(() => _localJob = updated);
        },
        onChapterStreaming: player is StreamingChapterPlayer
            ? (chapter, source) async {
                // A dead live chapter (its conversion was cancelled, for
                // example with the Activity that owned it) is converted again.
                (player as StreamingChapterPlayer).onLiveChapterFailed =
                    (failedChapter, _) async {
                      if (!mounted) return;
                      final last =
                          _readerListeningPosition ?? _activeListeningStart;
                      await _startLocalConversion(
                        playbackChapterIndex: failedChapter,
                        readerPosition: ReaderListeningPosition(
                          failedChapter,
                          last != null && last.chapterIndex == failedChapter
                              ? last.textOffset
                              : 0,
                        ),
                      );
                    };
                if (!mounted || generation != _localConversionGeneration) {
                  source.fail(StateError('Reader conversion replaced'));
                  return;
                }
                // An on-demand seek needs the finished, seekable chapter.
                if (_chapterPreparation.holdsStreaming(chapter.index)) return;
                (player as StreamingChapterPlayer).registerGrowingChapter(
                  chapter.index,
                  source,
                );
                final offset = startOffsetOf(chapter.index);
                final estimatedSeconds = estimateChapterDurationSeconds(
                  text: chapter.text,
                  textOffset: offset,
                );
                final cp = ChapterProgress(
                  index: chapter.index,
                  name: chapter.name,
                  status: 'running',
                  downloadUrl: Uri(
                    scheme: 'growing',
                    path: source.requestId,
                  ).toString(),
                  chars: chapter.text.runes.length,
                  durationSeconds: estimatedSeconds > 0
                      ? estimatedSeconds
                      : null,
                  progressRatio: 0.0,
                  textOffset: offset,
                );
                final existing = _playableChapters.indexWhere(
                  (item) => item.index == chapter.index,
                );
                if (existing < 0) {
                  _playableChapters.add(cp);
                } else {
                  _playableChapters[existing] = cp;
                }
                _playableChapters.sort((a, b) => a.index.compareTo(b.index));
                await player.setQueue(List.of(_playableChapters));
                if (!_isCurrentConversion(generation)) return;
                // A next/previous button waits for exactly this: the chapter is queued.
                _chapterQueueUpdated();
                _scheduleRequestedPlayback(player, generation);
              }
            : null,
        onChapterCompleted: (chapter, path, updated) async {
          if (!_isCurrentConversion(generation)) return;
          final cp = ChapterProgress(
            index: chapter.index,
            name: chapter.name,
            status: 'completed',
            downloadUrl: Uri.file(path).toString(),
            chars: chapter.text.runes.length,
            progressRatio: 1.0,
            textOffset: startOffsetOf(chapter.index),
          );
          if (player is StreamingChapterPlayer) {
            (player as StreamingChapterPlayer).finishGrowingChapter(
              chapter.index,
              path,
            );
          }
          final existing = _playableChapters.indexWhere(
            (c) => c.index == cp.index,
          );
          if (existing < 0) {
            _playableChapters.add(cp);
            _playableChapters.sort((a, b) => a.index.compareTo(b.index));
          } else {
            _playableChapters[existing] = cp;
          }
          await player.setQueue(List.of(_playableChapters));
          if (!_isCurrentConversion(generation)) return;
          _chapterQueueUpdated();
          _scheduleRequestedPlayback(player, generation);
          _localJob = updated;
        },
      );
      if (!_isCurrentConversion(generation)) return;
      _localJob = job;
      if (job.coversFullSource(
        conversionChapters.map((chapter) => chapter.index),
      )) {
        _markBookOffline();
      }
      setState(() => _isConverting = false);
    } catch (e) {
      if (!_isCurrentConversion(generation)) return;
      if (_localJob != null &&
          _localJob!.status == LocalConversionJobStatus.running) {
        final failed = await coordinator.failChapter(
          _localJob!,
          _localJob!.currentChapterIndex ?? 0,
          e.toString(),
        );
        if (!_isCurrentConversion(generation)) return;
        _localJob = failed;
      }
      if (!_isCurrentConversion(generation)) return;
      if (isBookLanguageUncertain(e) && await _recoverBookLanguage(e)) {
        if (!_isCurrentConversion(generation)) return;
        await _runLocalPlaybackConversion(
          playbackChapterIndex: playbackChapterIndex,
          generation: generation,
          readerPosition: readerPosition,
          explicitNarration: explicitNarration,
        );
        return;
      }
      if (!_isCurrentConversion(generation)) return;
      _showConversionError(e);
      setState(() => _isConverting = false);
    } finally {
      if (generation == _localConversionGeneration) {
        _platformVoiceSession.end();
        _activeConversionService = null;
      }
    }
  }

  /// Asks which language the undetectable passage (or book) is in and stores
  /// the answer; true when the conversion should run again with it.
  Future<bool> _recoverBookLanguage(Object error) async {
    if (!mounted) return false;
    final choice = await showBookLanguagePicker(
      context,
      allowsAutomatic: false,
      selected: BookLanguageUncertain.decode(error)?.preselect,
      inconclusive: true,
    );
    if (choice == null || choice.isEmpty || !mounted) return false;
    await ref
        .read(bookLanguageCorrectionsProvider)
        .set(
          choice,
          bookId: widget.bookId,
          passage: BookLanguageUncertain.decode(error)?.passage(choice),
        );
    return true;
  }

  /// The narration this NEW job should use for the book's language. Only a
  /// per-language choice changes anything; see [resolvePlaybackNarration].
  Future<PlaybackNarration> _resolveNarration(
    EmbeddedConverter converter,
    String inputPath,
    TtsPreferences base, {
    int? androidApi,
    bool explicit = false,
  }) => resolvePlaybackNarration(
    explicitSelection: explicit,
    converter: converter,
    cache: ref.read(bookLanguageCacheProvider),
    bookId: widget.bookId,
    bookPath: inputPath,
    configured: base,
    choices: ref.read(languageModelChoicesProvider),
    correctedLanguage: ref
        .read(bookLanguageCorrectionsProvider)
        .decision(widget.bookId)
        .bookLanguage,
    // The voice the listener chose for this book reads its main language (Rust: source book_voice).
    bookVoice: ref.read(bookVoiceProvider(widget.bookId)),
    // Fresh at each job start: the cached list may predate an install.
    installedModelIds: () {
      ref.invalidate(installedNarrationModelIdsProvider);
      return ref.read(installedNarrationModelIdsProvider.future);
    },
    systemVoices: () => ref.read(systemVoiceLanguagesProvider.future),
    platform: switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.macOS => 'Macos',
      TargetPlatform.iOS => 'Ios',
      _ => 'Linux',
    },
    androidApi: androidApi,
  );

  /// A bilingual or multilingual book: say, before the narration starts and without blocking it,
  /// which of its languages have no installed voice (they are read with the main voice).
  /// Installing a model stays an explicit action in the Models screen.
  Future<void> _warnAboutMissingLanguageModels(
    EmbeddedConverter converter,
    String inputPath,
    TtsPreferences base, {
    int? androidApi,
  }) async {
    final missing = await missingProfileLanguages(
      converter: converter,
      cache: ref.read(bookLanguageCacheProvider),
      bookId: widget.bookId,
      bookPath: inputPath,
      configured: base,
      choices: ref.read(languageModelChoicesProvider),
      correctedLanguage: ref
          .read(bookLanguageCorrectionsProvider)
          .decision(widget.bookId)
          .bookLanguage,
      installedModelIds: () =>
          ref.read(installedNarrationModelIdsProvider.future),
      systemVoices: () => ref.read(systemVoiceLanguagesProvider.future),
      platform: switch (defaultTargetPlatform) {
        TargetPlatform.android => 'Android',
        TargetPlatform.windows => 'Windows',
        TargetPlatform.macOS => 'Macos',
        TargetPlatform.iOS => 'Ios',
        _ => 'Linux',
      },
      androidApi: androidApi,
    );
    // Once per book and language: the notice is not repeated at every playback start.
    final unseen = await BookLanguageNotices(ref.read(sharedPrefsProvider))
        .unseen(widget.bookId, missing);
    if (mounted && unseen.isNotEmpty) {
      showMissingProfileModelsNotice(context, unseen);
    }
  }

  /// Nothing usable is installed for the book's language: stop before any job
  /// exists and offer the Models screen at that language.
  Future<void> _offerModelsFor(MissingNarration missing, int generation) async {
    if (!mounted) return;
    setState(() => _isConverting = false);
    await showMissingNarrationDialog(
      context,
      language: missing.language,
      idealModelId: missing.ideal?.modelId,
    );
  }
}
