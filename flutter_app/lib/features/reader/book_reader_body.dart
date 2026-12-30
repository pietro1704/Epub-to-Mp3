part of '../library/book_open_screen.dart';

/// Counts reader body builds so a test can prove unrelated library changes do not rebuild it.
@visibleForTesting
int debugReaderBodyBuilds = 0;

class _BookReaderBody extends ConsumerWidget {
  const _BookReaderBody({
    required this.bookId,
    required this.phase,
    required this.errorMessage,
    required this.fulltext,
    required this.localJob,
    required this.resourcePolicy,
    required this.isConverting,
    required this.playableChapters,
    required this.onRetry,
    required this.onListeningPosition,
    required this.onNarrationChanged,
    required this.onListenFrom,
    this.downloadActions,
  });

  final String bookId;
  final _Phase phase;
  final String? errorMessage;
  final EbookFulltext? fulltext;
  final LocalConversionJob? localJob;
  final PlaybackFirstResourcePolicy resourcePolicy;
  final bool isConverting;
  final List<ChapterProgress> playableChapters;
  final VoidCallback onRetry;
  final ValueChanged<ReaderListeningPosition?> onListeningPosition;
  final Future<void> Function(
    TtsSelection selection,
    ReaderListeningPosition? sentence,
  )
  onNarrationChanged;
  final Future<void> Function(ReaderListeningPosition position) onListenFrom;
  final ReaderDownloadActions? downloadActions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    debugReaderBodyBuilds++;
    final t = AppLocalizations.of(context)!;
    // Only what this body shows: other book fields (resume position, tags, last played)
    // change often and must not rebuild the reader.
    final shown = ref.watch(
      libraryStoreProvider.select((library) {
        for (final candidate in library.books) {
          if (candidate.id == bookId) {
            return (
              title: candidate.resolvedTitle,
              path: candidate.filePath,
              cover: candidate.displayCoverBase64,
            );
          }
        }
        return null;
      }),
    );
    final bookTitle = shown?.title ?? '';

    if (shown != null && isPdfFilePath(shown.path)) {
      Future<PdfPausedAudio?> audioAt({required bool playing}) async {
        final player = ref.read(globalAudioPlayerProvider);
        final index = player.currentIndexValue;
        if (player.isPlaying != playing ||
            player.currentBookId != bookId ||
            index == null) {
          return null;
        }
        final book = await ref.read(localFulltextCacheProvider).read(bookId);
        final queue = player.chapterIndexForPlayerIndex(index);
        if (book == null || queue < 0 || queue >= player.chapters.length) {
          return null;
        }
        final source = player.chapters[queue].index;
        if (source < 0 || source >= book.chapters.length) return null;
        final position = queuedAudioSentenceStart(
          chapter: book.chapters[source],
          position: source,
          audio: player.chapters[queue],
          seconds: player.positionSeconds,
          durationSeconds: player.durationSeconds,
          anchoredOffset: player.estimatedSourceOffsetAt(
            Duration(microseconds: (player.positionSeconds * 1e6).round()),
          ),
        );
        if (position == null) return null;
        final seconds = player.positionSeconds.floor();
        return (
          position: position,
          time: '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
        );
      }

      final converter = ref.read(embeddedConverterProvider);
      return PdfReaderScreen(
        key: ValueKey((bookId, shown.path)),
        onBack: () => ref.read(appDestinationProvider.notifier).state =
            AppDestination.library,
        bookId: bookId,
        title: bookTitle,
        filePath: shown.path,
        prefs: ref.watch(sharedPrefsProvider),
        layout: ref.watch(appliedReaderSettingsProvider(bookId)).readerLayout,
        repairOcrWordBoxes: switch (converter) {
          AndroidEmbeddedConverter() => converter.repairPdfWordBoxes,
          DesktopEmbeddedConverter() => converter.repairPdfWordBoxes,
          _ => null,
        },
        // Opening a PDF does not parse it (the OCR pass is costly): the list shows from the cached
        // parse, else the Contents action parses the file (converter-core outline) and caches it.
        loadContents: () async {
          final book = await ref.read(localFulltextCacheProvider).read(bookId);
          return book == null ? const [] : pdfContentsRows(book);
        },
        parseContents: () => loadPdfContents(
          readCached: () => ref.read(localFulltextCacheProvider).read(bookId),
          parseAndCache: () async {
            final cache = ref.read(localFulltextCacheProvider);
            final parsed = await converter.parse(
              inputPath: shown.path,
              jobId: bookId,
            );
            await cache.save(parsed, bookId);
            return parsed;
          },
        ),
        loadNarration: () => loadPdfReadingAudioMap(
          readBook: () => ref.read(localFulltextCacheProvider).read(bookId),
          readPageTexts: () async =>
              withOcrPageTexts(shown.path, await readPdfPageTexts(shown.path)),
        ),
        onListenFrom: onListenFrom,
        onListeningPosition: onListeningPosition,
        pausedAudio: () => audioAt(playing: false),
        playingAudio: () => audioAt(playing: true),
        pauseAudio: () => ref.read(globalAudioPlayerProvider).pause(),
        resumeAudio: () => ref.read(globalAudioPlayerProvider).play(),
        followNarration: pdfFollowPositions(
          ref.read(globalAudioPlayerProvider),
          bookId,
          () => ref.read(localFulltextCacheProvider).read(bookId),
        ),
        narrationPairRequest: () => ref.read(readerPairRequestProvider),
        onPairedChanged: (paired) =>
            ref.read(readerNarrationPairedProvider.notifier).state = paired,
        onChromeVisibility: (visible) =>
            ref.read(readerChromeVisibleProvider.notifier).state = visible,
      );
    }

    switch (phase) {
      case _Phase.resolving:
        return Scaffold(
          appBar: AppBar(title: Text(bookTitle)),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(t.parsingBook),
              ],
            ),
          ),
        );

      case _Phase.error:
        return Scaffold(
          appBar: AppBar(title: Text(bookTitle)),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  t.parsingFailed,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (errorMessage != null) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      errorMessage!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: Text(t.retry),
                ),
              ],
            ),
          ),
        );

      case _Phase.ready:
        final cover = shown?.cover;
        final coverArt = cover != null ? _decodeCover(cover) : null;
        final player = ref.read(globalAudioPlayerProvider);
        return Scaffold(
          body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => resourcePolicy.recordReaderInteraction(),
            onPointerMove: (_) => resourcePolicy.recordReaderInteraction(),
            child: Stack(
              children: [
                InstantReaderView(
                  fulltext: fulltext!,
                  onNarrationChanged: onNarrationChanged,
                  onListenFrom: onListenFrom,
                  downloadActions: downloadActions,
                  onVisibleTextOffset: (chapter, offset) {
                    if (offset == null ||
                        chapter < 0 ||
                        chapter >= fulltext!.chapters.length) {
                      onListeningPosition(null);
                      return;
                    }
                    try {
                      onListeningPosition(
                        fulltext!.chapters[chapter].html?.trim().isNotEmpty ==
                                true
                            ? ReaderListeningPosition(chapter, offset)
                            : ReaderListeningPosition.fromSourceScalar(
                                chapter,
                                fulltext!.chapters[chapter].text,
                                offset,
                              ),
                      );
                    } on FormatException {
                      onListeningPosition(null);
                    }
                  },
                  bookId: bookId,
                  coverArt: coverArt,
                  player: player,
                  initialChapterIndex: playableChapters.isEmpty
                      ? 0
                      : ResumePositionRouter(
                                  playableChapters: List.of(playableChapters),
                                )
                                .restoreTarget(
                                  saved: ref
                                      .read(resumeStoreProvider)
                                      .loadBookPosition(bookId),
                                  savedTextOffset: ref
                                      .read(resumeStoreProvider)
                                      .loadBookTextOffset(bookId),
                                )
                                ?.queueIndex ??
                            0,
                ),
                if (isConverting)
                  const Positioned(
                    right: 24,
                    bottom: 24,
                    child: Card(
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
    }
  }

  static Uint8List? _decodeCover(String base64str) =>
      CoverDecoder.decode(base64str);
}
