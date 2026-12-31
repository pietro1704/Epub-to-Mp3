// Android A8: with chapters 0 and 20 restored in the queue, "Play from here" in a chapter between
// them played chapter 0 (the Epigraph). The new chapter rebuilt the platform queue, just_audio
// dropped the seek made before its first load, the reader followed to chapter 0 and that cancelled
// the conversion of the held place.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_view.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/mock_just_audio_platform.dart';

const _held = 40;

AudioPlayerService _realPlayer() => AudioPlayerService(
  player: AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  ),
);

ChapterProgress _completed(int index, [String take = 'a']) => ChapterProgress(
  index: index,
  name: 'Chapter $index',
  status: 'completed',
  downloadUrl: Uri.file('/fixture/$index$take.mp3').toString(),
);

int? _playingChapter(AudioPlayerService player) {
  final index = player.currentIndexValue;
  return index == null
      ? null
      : player.chapters[player.chapterIndexForPlayerIndex(index)].index;
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

class _Cache extends LocalFulltextCache {
  _Cache() : super(directoryProvider: () async => throw StateError('unused'));
  final Map<String, EbookFulltext> _store = {};
  @override
  Future<EbookFulltext?> read(String bookId) async => _store[bookId];
  @override
  Future<void> save(EbookFulltext payload, String bookId) async =>
      _store[bookId] = payload;
  @override
  Future<void> evict(String bookId) async => _store.remove(bookId);
}

/// Four chapters. Chapter 1 never finishes from its start; the held place in chapter 2 streams its
/// first audio and then waits for [gate].
class _Converter extends UnavailableEmbeddedConverter
    implements
        PositionedChapterConverter,
        StreamingChapterConverter,
        CancellableEmbeddedConverter {
  final calls = <(int, int)>[];
  final cancelled = <String>[];
  final gate = Completer<void>();
  final _running = <String, Completer<void>>{};
  GrowingChapterAudioSource? heldSource;

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async => EbookFulltext.fromJson({
    'jobId': jobId,
    'bookTitle': 'The Lord of the Rings',
    'chapters': [
      for (var i = 0; i < 4; i++)
        {'index': i, 'name': 'Chapter $i', 'text': 'Text of chapter $i. ' * 20},
    ],
  });

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) => convertPositionedChapter(
    inputPath: inputPath,
    outputPath: outputPath,
    chapterIndex: chapterIndex,
    textOffset: 0,
  );

  @override
  Future<ConvertedChapterAudio> streamChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) => throw UnimplementedError();

  @override
  Future<void> cancelStreamingChapter(String outputPath) =>
      cancelConversion(outputPath: outputPath);

  @override
  Future<void> cancelConversion({String? inputPath, String? outputPath}) async {
    final running = _running[outputPath];
    if (running == null || running.isCompleted) return;
    cancelled.add(outputPath!);
    running.completeError(EmbeddedConversionFailure('CANCELLED', 'cancelled'));
  }

  @override
  Future<ConvertedChapterAudio> convertPositionedChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    required int textOffset,
    String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio,
  }) async {
    calls.add((chapterIndex, textOffset));
    final directory = Directory(outputPath)..createSync(recursive: true);
    final audio = File(
      '${directory.path}/chapter-$chapterIndex-$textOffset.mp3',
    )..writeAsBytesSync([0x49, 0x44, 0x33, 1]);
    final held = chapterIndex == 2 && textOffset == _held;
    if (held || chapterIndex == 1 && textOffset == 0) {
      final running = _running[outputPath] = Completer<void>();
      // Observed here too: a cancellation may arrive before the await below.
      running.future.ignore();
      if (held && onFirstAudio != null) {
        heldSource = GrowingChapterAudioSource('/held-${calls.length}');
        await onFirstAudio(heldSource!);
      }
      await Future.any([running.future, if (held) gate.future]);
      heldSource?.complete(completedPath: audio.path);
    }
    return ConvertedChapterAudio(
      chapterIndex: chapterIndex,
      path: audio.path,
      title: 'Chapter $chapterIndex',
      textOffset: textOffset,
    );
  }
}

Future<void> _until(WidgetTester t, bool Function() done, String what) async {
  for (var i = 0; !done(); i++) {
    if (i > 250) fail(what);
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AudioPlayerService', () {
    late MockJustAudioPlatform platform;
    late AudioPlayerService player;

    setUp(() {
      platform = MockJustAudioPlatform();
      JustAudioPlatform.instance = platform;
      player = _realPlayer();
    });

    tearDown(() => player.dispose());

    test(
      'a chapter chosen before the first load is the one that plays',
      () async {
        await player.setQueue([_completed(0), _completed(20)]);
        await player.setQueue([_completed(0), _completed(1), _completed(20)]);
        await player.seek(Duration.zero, index: 1);
        await player.play();
        await _settle();

        expect(_playingChapter(player), 1);
      },
    );

    test('a place chosen before the first load is where it plays', () async {
      await player.setQueue([_completed(0), _completed(1), _completed(20)]);
      await player.seek(const Duration(seconds: 7), index: 1);
      await player.play();
      await _settle();

      expect(_playingChapter(player), 1);
      expect(
        player.raw.position,
        greaterThanOrEqualTo(const Duration(seconds: 7)),
      );
    });

    test(
      'a chapter inserted before the playing one does not move playback',
      () async {
        await player.setQueue([_completed(0), _completed(20)]);
        await player.raw.load();
        await player.seek(const Duration(seconds: 5), index: 1);
        await player.play();
        await _settle();
        final seen = <int?>[];
        final subscription = player.currentIndex.listen(
          (index) => seen.add(_playingChapter(player)),
        );
        await _settle();
        final loads = platform.loadedUris.length;

        await player.setQueue([_completed(0), _completed(1), _completed(20)]);
        await _settle();

        expect(_playingChapter(player), 20);
        expect(seen.toSet(), {
          20,
        }, reason: 'no other chapter is ever announced');
        expect(
          platform.loadedUris.length,
          loads + 1,
          reason: 'only the new item is loaded',
        );
        await subscription.cancel();
      },
    );

    test(
      'replacing the audio of the playing chapter keeps that chapter',
      () async {
        await player.setQueue([_completed(0), _completed(1), _completed(20)]);
        await player.raw.load();
        await player.seek(Duration.zero, index: 1);
        await player.play();
        await _settle();

        await player.setQueue([
          _completed(0),
          _completed(1, 'b'),
          _completed(20),
        ]);
        await _settle();

        expect(_playingChapter(player), 1);
      },
    );
  });

  testWidgets(
    'Play from here between two restored chapters plays the held chapter',
    (t) async {
      JustAudioPlatform.instance = MockJustAudioPlatform();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      late Directory directory;
      await t.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'play-from-here-held-',
        );
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => directory.path);
      final book = BookEntity(
        id: 'lotr',
        title: 'The Lord of the Rings',
        filePath: '/tmp/lotr.epub',
        displayFilename: 'lotr.epub',
        addedAt: DateTime(2025),
      );
      SharedPreferences.setMockInitialValues({
        'library.books.v1': '[${book.encode()}]',
        'readPos_ch_lotr': 2,
      });
      final prefs = await SharedPreferences.getInstance();
      final converter = _Converter();
      final cache = _Cache();
      late AudioPlayerService earlier;
      late AudioPlayerService player;
      await t.runAsync(() async => earlier = _realPlayer());
      player = earlier;
      final pending = <Future<void>>[];

      /// One run of the app, from launch with whatever the earlier runs left on disk.
      Future<Future<void> Function(int, int)> launch(
        AudioPlayerService audio,
      ) async {
        await t.pumpWidget(
          ProviderScope(
            key: ObjectKey(audio),
            overrides: [
              sharedPrefsProvider.overrideWithValue(prefs),
              localFulltextCacheProvider.overrideWithValue(cache),
              globalAudioPlayerProvider.overrideWithValue(audio),
              embeddedConverterProvider.overrideWithValue(converter),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: BookOpenScreen(bookId: 'lotr')),
            ),
          ),
        );
        await t.pumpAndSettle();
        final listenFrom = t
            .widget<InstantReaderView>(find.byType(InstantReaderView))
            .onListenFrom!;
        return (chapter, offset) => t.runAsync(
          () async =>
              pending.add(listenFrom(ReaderListeningPosition(chapter, offset))),
        );
      }

      int shownChapter() =>
          t.widget<ReaderView>(find.byType(ReaderView)).chapter.index;
      try {
        // An earlier run leaves finished audio of chapters 3 and 0 behind.
        var listen = await launch(earlier);
        await listen(3, 0);
        await _until(t, () => earlier.isPlaying, 'chapter 3 plays');
        await listen(0, 0);
        await _until(
          t,
          () => converter.calls.contains((1, 0)),
          'chapter 1 is being synthesized',
        );
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump();

        // A new run: its player has not played yet.
        await t.runAsync(() => earlier.dispose());
        await t.runAsync(() async => player = _realPlayer());
        listen = await launch(player);
        final shown = shownChapter();
        final cancelledBefore = converter.cancelled.length;

        await listen(2, _held);
        await _until(t, () => converter.heldSource != null, 'first audio');
        await _until(t, () => player.isPlaying, 'playback starts');
        for (var i = 0; i < 25; i++) {
          await t.pump();
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }

        expect(
          converter.calls.where((call) => call == (2, _held)),
          hasLength(1),
          reason:
              'the held place is converted once, not cancelled and restarted',
        );
        expect(
          converter.cancelled.length,
          cancelledBefore,
          reason: 'the held conversion is never cancelled',
        );
        expect(player.chapters.map((c) => c.index), [0, 2, 3]);
        expect(_playingChapter(player), 2);
        expect(shownChapter(), shown);
      } finally {
        if (!converter.gate.isCompleted) converter.gate.complete();
        await t.runAsync(() async {
          await Future.wait(pending)
              .timeout(const Duration(seconds: 5), onTimeout: () => const []);
        });
        await t.pumpWidget(const SizedBox.shrink());
        await t.runAsync(
          () => player.dispose().timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          ),
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
        await t.runAsync(() async => directory.delete(recursive: true));
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
