// Android A8 (2026-12-31): "Play from here" in a chapter whose conversion was already running
// showed Play instead of loading for the seconds the running conversion took to stop.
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
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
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

/// Four chapters. Chapter 1 streams its first audio and then waits for [gate]; cancelling it
/// takes until [stopped].
class _Converter extends UnavailableEmbeddedConverter
    implements
        PositionedChapterConverter,
        StreamingChapterConverter,
        CancellableEmbeddedConverter {
  final calls = <(int, int)>[];
  final cancelled = <String>[];
  final gate = Completer<void>();

  /// A cancelled conversion only stops once this completes, as the native one takes seconds.
  final stopped = Completer<void>();
  final _running = <String, Completer<void>>{};
  GrowingChapterAudioSource? heldSource;
  void Function(int textOffset)? onHeldChapter;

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
    final source = heldSource;
    unawaited(
      stopped.future.then((_) {
        source?.fail(StateError('Chapter stream cancelled'));
        if (!running.isCompleted) {
          running.completeError(
            EmbeddedConversionFailure('CANCELLED', 'cancelled'),
          );
        }
      }),
    );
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
    final held = chapterIndex == 1;
    if (held) {
      onHeldChapter?.call(textOffset);
      final running = _running[outputPath] = Completer<void>();
      // Observed here too: a cancellation may arrive before the await below.
      running.future.ignore();
      if (held && onFirstAudio != null) {
        heldSource = GrowingChapterAudioSource('/held-${calls.length}');
        await onFirstAudio(heldSource!);
      }
      await Future.any([running.future, gate.future]);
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

  testWidgets(
    'Play from here shows loading while the running conversion stops',
    (t) async {
      JustAudioPlatform.instance = MockJustAudioPlatform();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      late Directory directory;
      await t.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'play-from-here-stopping-',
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
      late AudioPlayerService player;
      await t.runAsync(() async => player = _realPlayer());
      final pending = <Future<void>>[];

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

      try {
        final listen = await launch(player);
        await listen(1, 0);
        await _until(t, () => converter.heldSource != null, 'first audio');
        await _until(t, () => player.isPlaying, 'playback starts');

        await listen(1, _held);
        await _until(
          t,
          () => converter.cancelled.isNotEmpty,
          'the running conversion is asked to stop',
        );
        await _until(
          t,
          () => player.isLoading && !player.isPlaying,
          'loading while the running conversion stops: '
          'loading=${player.isLoading} playing=${player.isPlaying}',
        );
        expect(converter.calls, isNot(contains((1, _held))));

        converter.stopped.complete();
        await _until(
          t,
          () => converter.calls.contains((1, _held)),
          'the held sentence is converted: ${converter.calls}',
        );
        await _until(t, () => player.isPlaying, 'the held sentence plays');
      } finally {
        if (!converter.stopped.isCompleted) converter.stopped.complete();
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
