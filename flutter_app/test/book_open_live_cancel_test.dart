import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/reader/reader_tab.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';
import 'support/fake_audio_player_service.dart';

class _MapFulltextCache extends LocalFulltextCache {
  _MapFulltextCache(this._books) : super(directoryProvider: _neverCalled);

  static Future<Never> _neverCalled() async =>
      throw StateError('should not be called');

  final Map<String, EbookFulltext> _books;

  @override
  Future<EbookFulltext?> read(String bookId) async => _books[bookId];

  @override
  Future<void> save(EbookFulltext fulltext, String bookId) async {
    _books[bookId] = fulltext;
  }
}

class _StreamingFakePlayer extends FakeAudioPlayerService
    implements StreamingChapterPlayer {
  final Map<int, GrowingChapterAudioSource> growing = {};
  final List<String> events = [];

  @override
  void registerGrowingChapter(
    int chapterIndex,
    GrowingChapterAudioSource source,
  ) {
    growing[chapterIndex] = source;
  }

  @override
  void finishGrowingChapter(int chapterIndex, String finalPath) {}

  @override
  set onLiveChapterFailed(
    Future<void> Function(int chapterIndex, double positionSeconds)? restart,
  ) {}

  @override
  Future<void> setQueue(List<ChapterProgress> chapters) async {
    if (chapters.isEmpty) {
      events.add('clearQueue');
      growing.clear();
    }
    await super.setQueue(chapters);
  }
}

class _StreamingLiveFakeConverter extends UnavailableEmbeddedConverter
    implements StreamingChapterConverter {
  _StreamingLiveFakeConverter(this.chunkFile, {this.events});

  final File chunkFile;
  final List<String>? events;
  final Map<String, Completer<void>> _inFlight = {};
  final Map<String, GrowingChapterAudioSource> _sources = {};
  final List<String> cancelledPaths = [];
  final Completer<void> firstAudioDelivered = Completer<void>();

  @override
  Future<ConvertedChapterAudio> streamChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) async {
    final source = GrowingChapterAudioSource(outputPath);
    final gate = Completer<void>();
    _sources[outputPath] = source;
    _inFlight[outputPath] = gate;
    await source.append(0, chunkFile.path);
    await onFirstAudio(source);
    if (!firstAudioDelivered.isCompleted) firstAudioDelivered.complete();
    await gate.future;
    throw EmbeddedConversionFailure('CANCELLED', 'cancelled');
  }

  @override
  Future<void> cancelStreamingChapter(String outputPath) async {
    events?.add('cancelConversion');
    cancelledPaths.add(outputPath);
    _sources[outputPath]?.fail(StateError('Chapter stream cancelled'));
    final gate = _inFlight.remove(outputPath);
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  void releaseAll() {
    for (final gate in List.of(_inFlight.values)) {
      if (!gate.isCompleted) gate.complete();
    }
    _inFlight.clear();
  }
}

class _LiveReaderFixture {
  _LiveReaderFixture({
    required this.directory,
    required this.prefs,
    required this.cache,
    required this.player,
    required this.converter,
    required this.handler,
    required this.previousPlatform,
  });

  static const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  final Directory directory;
  final SharedPreferences prefs;
  final _MapFulltextCache cache;
  final _StreamingFakePlayer player;
  final _StreamingLiveFakeConverter converter;
  final BackgroundAudioHandler handler;
  final TargetPlatform? previousPlatform;

  static Future<_LiveReaderFixture> create(
    WidgetTester tester, {
    required List<String> bookIds,
  }) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    late Directory directory;
    late File chunkFile;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('live-cancel-');
      chunkFile = File('${directory.path}/chunk-0.mp3');
      await chunkFile.writeAsBytes(List.filled(64, 1));
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (_) async => directory.path);

    final books = [
      for (final id in bookIds)
        BookEntity(
          id: id,
          title: 'Book $id',
          filePath: '${directory.path}/$id.epub',
          displayFilename: '$id.epub',
          addedAt: DateTime(2026),
        ),
    ];
    SharedPreferences.setMockInitialValues({
      'library.books.v1': '[${books.map((b) => b.encode()).join(',')}]',
    });
    final prefs = await SharedPreferences.getInstance();
    final cache = _MapFulltextCache({
      for (final id in bookIds)
        id: EbookFulltext(
          jobId: id,
          bookTitle: 'Book $id',
          chapters: [
            FulltextChapter(index: 0, name: 'Ch 1', text: 'Book $id text.'),
          ],
        ),
    });
    final player = _StreamingFakePlayer();
    final converter = _StreamingLiveFakeConverter(
      chunkFile,
      events: player.events,
    );
    final handler = BackgroundAudioHandler(player);
    addTearDown(handler.dispose);
    return _LiveReaderFixture(
      directory: directory,
      prefs: prefs,
      cache: cache,
      player: player,
      converter: converter,
      handler: handler,
      previousPlatform: previousPlatform,
    );
  }

  Widget wrap(Widget home) => ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      localFulltextCacheProvider.overrideWithValue(cache),
      globalAudioPlayerProvider.overrideWithValue(player),
      embeddedConverterProvider.overrideWithValue(converter),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );

  Future<void> tearDown(WidgetTester tester, bool Function() isDone) async {
    converter.releaseAll();
    await _waitFor(tester, isDone, attempts: 400);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    debugDefaultTargetPlatformOverride = previousPlatform;
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }
}

Future<bool> _waitFor(
  WidgetTester tester,
  bool Function() predicate, {
  int attempts = 150,
}) async {
  for (var attempt = 0; attempt < attempts; attempt++) {
    if (predicate()) return true;
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  return predicate();
}

void main() {
  setUp(FakeConverterCoreJson.install);
  testWidgets(
    'opening another book while live narration plays clears playback to idle before cancelling',
    (tester) async {
      final fixture = await _LiveReaderFixture.create(
        tester,
        bookIds: const ['book-a', 'book-b'],
      );
      final activeBook = ValueNotifier<String>('book-a');
      addTearDown(activeBook.dispose);
      var conversionDone = false;

      try {
        await tester.pumpWidget(
          fixture.wrap(
            Scaffold(
              body: ValueListenableBuilder<String>(
                valueListenable: activeBook,
                builder: (_, id, _) => BookOpenScreen(bookId: id),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BookOpenScreen)),
        );
        unawaited(
          container
              .read(playbackRequestProvider)!()
              .whenComplete(() => conversionDone = true)
              .catchError((_) {}),
        );
        final started = await _waitFor(
          tester,
          () =>
              fixture.converter.firstAudioDelivered.isCompleted &&
              fixture.player.isPlaying &&
              fixture.handler.playbackState.value.playing,
        );
        expect(started, isTrue);

        // Switch to book-b (same widget position -> didUpdateWidget).
        activeBook.value = 'book-b';
        await tester.pump();
        await _waitFor(
          tester,
          () =>
              fixture.converter.cancelledPaths.isNotEmpty &&
              !fixture.player.hasQueuedAudio &&
              fixture.player.phase == PlaybackPhase.idle &&
              fixture.handler.playbackState.value.processingState ==
                  AudioProcessingState.idle,
          attempts: 400,
        );

        expect(fixture.converter.cancelledPaths, isNotEmpty);
        expect(fixture.player.hasQueuedAudio, isFalse);
        expect(fixture.player.phase, PlaybackPhase.idle);
        expect(fixture.player.isPlaying, isFalse);
        expect(fixture.player.currentBookId, 'book-b');
        expect(fixture.handler.playbackState.value.playing, isFalse);
        expect(
          fixture.handler.playbackState.value.processingState,
          AudioProcessingState.idle,
        );
        expect(
          fixture.player.events,
          containsAllInOrder(['clearQueue', 'cancelConversion']),
        );
      } finally {
        await fixture.tearDown(tester, () => conversionDone);
      }
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  testWidgets(
    'disposing BookOpenScreen while live narration plays stops playback cleanly to idle',
    (tester) async {
      final fixture = await _LiveReaderFixture.create(
        tester,
        bookIds: const ['book-a'],
      );
      final showReader = ValueNotifier<bool>(true);
      addTearDown(showReader.dispose);
      var conversionDone = false;

      try {
        await tester.pumpWidget(
          fixture.wrap(
            Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: showReader,
                builder: (_, visible, _) => visible
                    ? const BookOpenScreen(bookId: 'book-a')
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(BookOpenScreen)),
        );
        unawaited(
          container
              .read(playbackRequestProvider)!()
              .whenComplete(() => conversionDone = true)
              .catchError((_) {}),
        );
        final started = await _waitFor(
          tester,
          () =>
              fixture.converter.firstAudioDelivered.isCompleted &&
              fixture.player.isPlaying &&
              fixture.handler.playbackState.value.playing,
        );
        expect(started, isTrue);

        // Unmount BookOpenScreen (e.g., book removed from library).
        showReader.value = false;
        await tester.pump();
        await _waitFor(
          tester,
          () =>
              fixture.converter.cancelledPaths.isNotEmpty &&
              !fixture.player.hasQueuedAudio &&
              fixture.player.phase == PlaybackPhase.idle &&
              fixture.handler.playbackState.value.processingState ==
                  AudioProcessingState.idle,
          attempts: 400,
        );

        expect(fixture.converter.cancelledPaths, isNotEmpty);
        expect(fixture.player.hasQueuedAudio, isFalse);
        expect(fixture.player.phase, PlaybackPhase.idle);
        expect(fixture.player.isPlaying, isFalse);
        expect(fixture.handler.playbackState.value.playing, isFalse);
        expect(
          fixture.handler.playbackState.value.processingState,
          AudioProcessingState.idle,
        );
      } finally {
        await fixture.tearDown(tester, () => conversionDone);
      }
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  testWidgets(
    'leaving the reader back to Library keeps live narration playing like iOS',
    (tester) async {
      final fixture = await _LiveReaderFixture.create(
        tester,
        bookIds: const ['book-a'],
      );
      var conversionDone = false;

      try {
        await tester.pumpWidget(
          fixture.wrap(
            Consumer(
              builder: (context, ref, _) {
                final destination = ref.watch(appDestinationProvider);
                final book = ref.watch(currentlyReadingBookIdProvider);
                final inReader =
                    destination == AppDestination.reader && book != null;
                return IndexedStack(
                  index: inReader ? 1 : 0,
                  children: [
                    const SizedBox.shrink(),
                    if (book != null)
                      const ReaderTab()
                    else
                      const SizedBox.shrink(),
                  ],
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(IndexedStack)),
        );
        container.read(currentlyReadingBookIdProvider.notifier).set('book-a');
        container.read(appDestinationProvider.notifier).state =
            AppDestination.reader;
        await tester.pumpAndSettle();

        unawaited(
          container
              .read(playbackRequestProvider)!()
              .whenComplete(() => conversionDone = true)
              .catchError((_) {}),
        );
        final started = await _waitFor(
          tester,
          () =>
              fixture.converter.firstAudioDelivered.isCompleted &&
              fixture.player.isPlaying &&
              fixture.handler.playbackState.value.playing,
        );
        expect(started, isTrue);

        // Leave reader to Library (without opening another book).
        container.read(appDestinationProvider.notifier).state =
            AppDestination.library;
        await tester.pump();

        expect(fixture.converter.cancelledPaths, isEmpty);
        expect(fixture.player.isPlaying, isTrue);
        expect(fixture.handler.playbackState.value.playing, isTrue);
        expect(
          fixture.handler.playbackState.value.processingState,
          AudioProcessingState.ready,
        );
      } finally {
        await fixture.tearDown(tester, () => conversionDone);
      }
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
