import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dart:io';
import 'dart:convert';

import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';

import 'support/fake_converter_core_json.dart';
import 'support/fake_audio_player_service.dart';

import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory cache that avoids real file I/O in tests.
class _FakeFulltextCache extends LocalFulltextCache {
  _FakeFulltextCache() : super(directoryProvider: _neverCalled);

  static Future<Never> _neverCalled() async =>
      throw StateError('should not be called');

  final Map<String, EbookFulltext> _store = {};

  @override
  Future<EbookFulltext?> read(String bookId) async => _store[bookId];

  @override
  Future<void> save(EbookFulltext payload, String bookId) async {
    _store[bookId] = payload;
  }

  @override
  Future<void> evict(String bookId) async {
    _store.remove(bookId);
  }
}

/// A parsed PDF with one chapter per page.
class _PagedPdfConverter extends _DesktopFakeConverter {
  final List<int> converted = [];

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async => EbookFulltext.fromJson({
    'jobId': jobId,
    'bookTitle': 'Paged book',
    'chapters': [
      for (final (index, text) in _pageTexts.indexed)
        {
          'index': index,
          'name': 'Page ${index + 1}',
          'text': text,
          'sourcePath': 'page-${index + 1}',
        },
    ],
  });

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) {
    converted.add(chapterIndex);
    return super.convertChapter(
      inputPath: inputPath,
      outputPath: outputPath,
      chapterIndex: chapterIndex,
      optionsJson: optionsJson,
    );
  }
}

const _pageTexts = [
  'O farol acendeu quando a noite chegou ao porto.',
  'A menina desenhou os barcos que voltavam da ilha.',
  'O carteiro contou as ondas antes de ir embora.',
];

class _DesktopFakeConverter extends UnavailableEmbeddedConverter {
  int parses = 0;
  final List<String?> options = [];
  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async {
    parses++;
    return EbookFulltext.fromJson({
      'jobId': jobId,
      'bookTitle': 'Desktop book',
      'chapters': [
        {
          'index': 0,
          'name': 'Chapter 0',
          'text': 'Um texto em português para ouvir.',
        },
      ],
    });
  }

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) async {
    options.add(optionsJson);
    final directory = Directory(outputPath);
    await directory.create(recursive: true);
    final audio = File('${directory.path}/chapter.mp3');
    await audio.writeAsBytes([0x49, 0x44, 0x33, 1]);
    return ConvertedChapterAudio(
      chapterIndex: chapterIndex,
      path: audio.path,
      title: 'Chapter 0',
    );
  }
}

class _ThreeChapterConverter extends _DesktopFakeConverter {
  final List<int> converted = [];
  int inFlight = 0;

  /// Time a chapter takes to write its audio, so a conversion is still running
  /// when the test ends (the real engine is never instantaneous either).
  static const _writeDelay = Duration(milliseconds: 300);

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async => EbookFulltext.fromJson({
    'jobId': jobId,
    'bookTitle': 'Desktop book',
    'chapters': [
      for (var i = 0; i < 3; i++)
        {
          'index': i,
          'name': 'Chapter $i',
          'text': 'Um texto em português para ouvir.',
        },
    ],
  });

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) async {
    converted.add(chapterIndex);
    inFlight++;
    try {
      await Future<void>.delayed(_writeDelay);
      return await super.convertChapter(
        inputPath: inputPath,
        outputPath: outputPath,
        chapterIndex: chapterIndex,
        optionsJson: optionsJson,
      );
    } finally {
      inFlight--;
    }
  }
}

class _PositionedFakeConverter extends _DesktopFakeConverter
    implements PositionedChapterConverter {
  final List<int> offsets = [];

  @override
  Future<ConvertedChapterAudio> convertPositionedChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    required int textOffset,
    String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio,
  }) async {
    offsets.add(textOffset);
    final audio = await convertChapter(
      inputPath: inputPath,
      outputPath: outputPath,
      chapterIndex: chapterIndex,
      optionsJson: optionsJson,
    );
    return ConvertedChapterAudio(
      chapterIndex: chapterIndex,
      path: audio.path,
      title: audio.title,
      textOffset: textOffset,
    );
  }
}

Future<SharedPreferences> _mockPrefs([Map<String, Object>? seed]) async {
  SharedPreferences.setMockInitialValues(seed ?? {});
  return SharedPreferences.getInstance();
}

Widget _wrap(
  SharedPreferences prefs,
  String bookId, {
  required LocalFulltextCache cache,
  List<String>? pdfPageTexts,
  AudioPlayerInterface? player,
  EmbeddedConverter? converter,
}) {
  return ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      localFulltextCacheProvider.overrideWithValue(cache),
      if (pdfPageTexts != null)
        pdfPageTextsProvider.overrideWithValue((_) async => pdfPageTexts),
      if (player != null) globalAudioPlayerProvider.overrideWithValue(player),
      if (converter != null)
        embeddedConverterProvider.overrideWithValue(converter),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: BookOpenScreen(bookId: bookId)),
    ),
  );
}

/// Waits until the conversion job that outlives the widget has wound down: no
/// chapter is being written and the directory tree stopped changing. A job that
/// never settles fails the test instead of being deleted underneath.
Future<void> _awaitConversionSettled(
  Directory directory,
  _ThreeChapterConverter converter,
) async {
  String snapshot() => directory
      .listSync(recursive: true)
      .map((e) => '${e.path}:${e is File ? e.lengthSync() : 0}')
      .join('|');
  var previous = snapshot();
  var stable = 0;
  for (var i = 0; i < 150 && stable < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final current = snapshot();
    stable = converter.inFlight == 0 && current == previous ? stable + 1 : 0;
    previous = current;
  }
  expect(
    stable,
    greaterThanOrEqualTo(5),
    reason: 'the conversion job never settled',
  );
}

void main() {
  setUp(FakeConverterCoreJson.install);
  testWidgets('a chapter chosen while the job is starting is converted', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final waiting = <Completer<void>>[];
    var open = false;
    late Directory directory;
    await t.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('early-jump-');
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          if (!open) {
            final gate = Completer<void>();
            waiting.add(gate);
            await gate.future;
          }
          return directory.path;
        });
    final book = BookEntity(
      id: 'desktop',
      title: 'Desktop book',
      filePath: '/tmp/desktop.epub',
      displayFilename: 'desktop.epub',
      addedAt: DateTime(2025),
    );
    final prefs = await _mockPrefs({'library.books.v1': '[${book.encode()}]'});
    final converter = _ThreeChapterConverter();
    final player = FakeAudioPlayerService();
    try {
      await t.pumpWidget(
        _wrap(
          prefs,
          'desktop',
          cache: _FakeFulltextCache(),
          player: player,
          converter: converter,
        ),
      );
      await t.pumpAndSettle();
      final container = ProviderScope.containerOf(
        t.element(find.byType(BookOpenScreen)),
      );
      await t.runAsync(() async {
        unawaited(container.read(playbackRequestProvider)!());
        // Let the start advance until the player can ask for chapters, then hold it.
        for (
          var i = 0;
          i < 100 && (player.onPrepareSourceChapter == null || waiting.isEmpty);
          i++
        ) {
          if (player.onPrepareSourceChapter == null && waiting.isNotEmpty) {
            waiting.removeAt(0).complete();
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        // Next chapter, far ahead, before the job is listening for chapter changes.
        unawaited(player.onPrepareSourceChapter!(2, seekable: false));
        open = true;
        for (final gate in waiting) {
          gate.complete();
        }
        for (var i = 0; i < 100 && !converter.converted.contains(2); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      expect(converter.converted, contains(2));
    } finally {
      await t.pumpWidget(const SizedBox.shrink());
      await player.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      await t.runAsync(() async {
        await _awaitConversionSettled(directory, converter);
        await directory.delete(recursive: true);
        // Nothing may write into the removed directory afterwards.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(
          directory.existsSync(),
          isFalse,
          reason: 'a conversion outlived the test',
        );
      });
    }
  });

  testWidgets('disposing during model-root lookup does not persist a job', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final enteredSupport = Completer<void>.sync();
    final releaseSupport = Completer<String>.sync();
    late Directory directory;
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('disposed-listen-');
    });
    final book = BookEntity(
      id: 'desktop',
      title: 'Desktop book',
      filePath: '/tmp/desktop.epub',
      displayFilename: 'desktop.epub',
      addedAt: DateTime(2025),
    );
    final prefs = await _mockPrefs({'library.books.v1': '[${book.encode()}]'});
    final converter = _DesktopFakeConverter();
    final player = FakeAudioPlayerService();
    Future<void>? pendingPlayback;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            if (!enteredSupport.isCompleted) enteredSupport.complete();
            return releaseSupport.future;
          }
          return directory.path;
        });
    try {
      await tester.pumpWidget(
        _wrap(
          prefs,
          'desktop',
          cache: _FakeFulltextCache(),
          player: player,
          converter: converter,
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BookOpenScreen)),
      );
      final listen = container.read(playbackRequestProvider);
      expect(listen, isNotNull);
      await tester.runAsync(() async {
        pendingPlayback = listen!();
      });
      // Advance fake-zone store futures and real filesystem I/O independently.
      for (
        var attempt = 0;
        attempt < 200 && !enteredSupport.isCompleted;
        attempt++
      ) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(
        enteredSupport.isCompleted,
        true,
        reason: 'Model-root lookup was not reached',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        releaseSupport.complete(directory.path);
        await pendingPlayback;
      });
      expect(
        prefs.getString('local-conversion.v1:desktop:local-desktop'),
        isNull,
      );
      expect(converter.options, isEmpty);
      expect(player.hasQueuedAudio, false);
      expect(player.isPlaying, false);
      expect(tester.takeException(), isNull);
    } finally {
      if (!releaseSupport.isCompleted) releaseSupport.complete(directory.path);
      await tester.runAsync(() async => await pendingPlayback);
      await tester.pumpWidget(const SizedBox.shrink());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = previousPlatform;
      await player.dispose();
      await tester.runAsync(() async => directory.delete(recursive: true));
    }
  });

  // Switching from an open book parses at once, with the viewer still unaware of the text.
  for (final switched in [false, true]) {
    testWidgets(
      'first Play on a PDF (switched from another book: $switched) starts at the page on screen',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        late Directory directory;
        await t.runAsync(() async {
          directory = await Directory.systemTemp.createTemp('pdf-first-play-');
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => directory.path);
        final book = BookEntity(
          id: 'paged',
          title: 'Paged book',
          filePath: '/tmp/paged.pdf',
          displayFilename: 'paged.pdf',
          addedAt: DateTime(2025),
        );
        final other = BookEntity(
          id: 'other',
          title: 'Other book',
          filePath: '/tmp/other.pdf',
          displayFilename: 'other.pdf',
          addedAt: DateTime(2025),
        );
        final prefs = await _mockPrefs({
          'library.books.v1': '[${book.encode()},${other.encode()}]',
          'reader.pdf.page.paged': 2,
        });
        final converter = _PagedPdfConverter();
        final player = FakeAudioPlayerService();
        final cache = _FakeFulltextCache();
        try {
          if (switched) {
            await t.pumpWidget(
              _wrap(
                prefs,
                'other',
                cache: cache,
                player: player,
                converter: converter,
                pdfPageTexts: _pageTexts,
              ),
            );
            await t.pumpAndSettle();
          }
          await t.pumpWidget(
            _wrap(
              prefs,
              'paged',
              cache: cache,
              player: player,
              converter: converter,
              pdfPageTexts: _pageTexts,
            ),
          );
          await t.pumpAndSettle();
          final container = ProviderScope.containerOf(
            t.element(find.byType(BookOpenScreen)),
          );
          // The job stays open while the player has chapters ahead: wait for the first
          // conversion only.
          await t.runAsync(() async {
            unawaited(container.read(playbackRequestProvider)!());
            for (var i = 0; i < 100 && converter.converted.isEmpty; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
          });
          expect(converter.converted.first, 1);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await player.dispose();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = null;
          await t.runAsync(() async {
            await directory.delete(recursive: true);
          });
        }
      },
      // The page is placed by converter-core (EPUB2MP3_CONVERTER_FFI).
      skip: !ConverterCoreJson.available,
    );
  }

  for (final (platform, extension) in [
    (TargetPlatform.linux, 'epub'),
    (TargetPlatform.windows, 'epub'),
    (TargetPlatform.linux, 'pdf'),
  ]) {
    testWidgets(
      '$platform $extension parses and listens through local Rust adapter without HTTP',
      (t) async {
        debugDefaultTargetPlatformOverride = platform;
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        late Directory directory;
        await t.runAsync(() async {
          directory = await Directory.systemTemp.createTemp(
            'desktop-listen-ui-',
          );
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => directory.path);
        final book = BookEntity(
          id: 'desktop',
          title: 'Desktop book',
          filePath: '/tmp/desktop.$extension',
          displayFilename: 'desktop.$extension',
          addedAt: DateTime(2025),
        );
        final prefs = await _mockPrefs({
          'library.books.v1': '[${book.encode()}]',
        });
        final converter = _DesktopFakeConverter();
        final player = FakeAudioPlayerService();
        try {
          await t.pumpWidget(
            _wrap(
              prefs,
              'desktop',
              cache: _FakeFulltextCache(),
              player: player,
              converter: converter,
            ),
          );
          await t.pumpAndSettle();
          expect(converter.parses, extension == 'pdf' ? 0 : 1);
          final container = ProviderScope.containerOf(
            t.element(find.byType(BookOpenScreen)),
          );
          final listen = container.read(playbackRequestProvider);
          expect(listen, isNotNull);
          await t.runAsync(() async {
            await listen!();
          });
          await t.pumpAndSettle();
          expect(converter.parses, 1);
          expect(converter.options, hasLength(1));
          expect(
            jsonDecode(
              converter.options.single!,
            )['tts_preferences']['primary']['model_id'],
            'piper-auto',
          );
          expect(player.hasQueuedAudio, true);
          expect(player.isPlaying, true);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await player.dispose();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = null;
          await t.runAsync(() async {
            await directory.delete(recursive: true);
          });
        }
      },
    );
  }

  for (final playing in [false, true]) {
    testWidgets('"Play from here" starts at the point with audio '
        '${playing ? 'playing' : 'paused'}', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      late Directory directory;
      await t.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('play-from-here-');
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => directory.path);
      final book = BookEntity(
        id: 'desktop',
        title: 'Desktop book',
        filePath: '/tmp/desktop.epub',
        displayFilename: 'desktop.epub',
        addedAt: DateTime(2025),
      );
      final prefs = await _mockPrefs({
        'library.books.v1': '[${book.encode()}]',
      });
      final converter = _PositionedFakeConverter();
      final player = FakeAudioPlayerService();
      try {
        await t.pumpWidget(
          _wrap(
            prefs,
            'desktop',
            cache: _FakeFulltextCache(),
            player: player,
            converter: converter,
          ),
        );
        await t.pumpAndSettle();
        Future<void> until(bool Function() done) => t.runAsync(() async {
          for (var i = 0; i < 100 && !done(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        final container = ProviderScope.containerOf(
          t.element(find.byType(BookOpenScreen)),
        );
        await t.runAsync(() async {
          unawaited(container.read(playbackRequestProvider)!());
        });
        await until(() => player.isPlaying);
        await t.pumpAndSettle();
        if (!playing) await t.runAsync(player.pause);
        final reader = t.widget<InstantReaderView>(
          find.byType(InstantReaderView),
        );
        await t.runAsync(() async {
          unawaited(reader.onListenFrom!(const ReaderListeningPosition(0, 9)));
        });
        await until(() => converter.offsets.contains(9) && player.isPlaying);
        expect(converter.offsets.last, 9);
        expect(player.isPlaying, true);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await player.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
        await t.runAsync(() async {
          await directory.delete(recursive: true);
        });
      }
    });
  }

  group('BookOpenScreen', () {
    testWidgets('shows reader when cached fulltext exists', (t) async {
      final book = BookEntity(
        id: 'cached-book',
        title: 'Cached Book',
        author: 'Author',
        filePath: '/tmp/cached.epub',
        displayFilename: 'cached.epub',
        addedAt: DateTime(2025, 1, 1),
      );
      final booksJson = '[${book.encode()}]';
      final prefs = await _mockPrefs({'library.books.v1': booksJson});

      final cache = _FakeFulltextCache();
      final fulltext = EbookFulltext.fromJson({
        'jobId': 'cached-book',
        'bookTitle': 'Cached Book',
        'bookAuthor': 'Author',
        'chapters': [
          {
            'index': 0,
            'name': 'Chapter 1',
            'text': 'This is the content of chapter one with enough text to be displayed properly.',
          },
        ],
      });
      cache._store['cached-book'] = fulltext;

      await t.pumpWidget(_wrap(prefs, 'cached-book', cache: cache));
      // Multiple pumps to drain microtask queue from the async _load().
      await t.pump();
      await t.pump();

      // Should show reader content (chapter title from InstantReaderView).
      expect(find.text('Chapter 1'), findsWidgets);
      // The Reader has no standalone conversion action; conversion is
      // requested by the persistent player's Play control.
      expect(find.text('Converter'), findsNothing);
    });

    testWidgets('shows error when parsing unavailable', (t) async {
      final prefs = await _mockPrefs();
      final cache = _FakeFulltextCache();

      await t.pumpWidget(_wrap(prefs, 'missing-book', cache: cache));
      // Let the async _load complete (cache miss => isSupported=false).
      await t.pump();
      await t.pump();

      // No local parser result is available for a missing book, so the
      // error state should render.
      expect(find.text('Could not open this book'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('BookOpenScreen does not render a duplicate play button', (
      t,
    ) async {
      final book = BookEntity(
        id: 'play-book',
        title: 'Play Book',
        author: 'Author',
        filePath: '/tmp/play.epub',
        displayFilename: 'play.epub',
        addedAt: DateTime(2025, 1, 1),
      );
      final booksJson = '[${book.encode()}]';
      final prefs = await _mockPrefs({'library.books.v1': booksJson});

      final cache = _FakeFulltextCache();
      cache._store['play-book'] = EbookFulltext.fromJson({
        'jobId': 'play-book',
        'bookTitle': 'Play Book',
        'bookAuthor': 'Author',
        'chapters': [
          {
            'index': 0,
            'name': 'Chapter 1',
            'text': 'Enough text to be displayed properly in the reader view.',
          },
        ],
      });

      final fakePlayer = FakeAudioPlayerService();

      await t.pumpWidget(
        _wrap(prefs, 'play-book', cache: cache, player: fakePlayer),
      );
      await t.pump();
      await t.pump();

      // The play button should be visible in the bottom bar.
      expect(find.byIcon(Icons.play_circle_filled), findsNothing);
    });

    testWidgets('cached book leaves conversion to the global shell', (t) async {
      final book = BookEntity(
        id: 'fallback-book',
        title: 'Fallback Book',
        filePath: '/tmp/fallback.epub',
        displayFilename: 'fallback.epub',
        addedAt: DateTime(2025, 1, 1),
      );
      final booksJson = '[${book.encode()}]';
      final prefs = await _mockPrefs({'library.books.v1': booksJson});

      final cache = _FakeFulltextCache();
      cache._store['fallback-book'] = EbookFulltext.fromJson({
        'jobId': 'fallback-book',
        'bookTitle': 'Fallback Book',
        'chapters': [
          {
            'index': 0,
            'name': 'Ch 1',
            'text': 'Some text content for conversion testing.',
          },
        ],
      });

      final fakePlayer = FakeAudioPlayerService();

      await t.pumpWidget(
        _wrap(prefs, 'fallback-book', cache: cache, player: fakePlayer),
      );
      await t.pump();
      await t.pump();

      // Audio conversion is intentionally controlled by the global shell.
      expect(find.byIcon(Icons.play_circle_filled), findsNothing);
    });
  });
}
