// Android A8: "Play from here" on a chapter that is not synthesized yet started other audio (the
// restored chapters, or an older file of the same chapter from its beginning) and pause did
// nothing while the player was loading.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

const _held = 40;

class _Cache extends LocalFulltextCache {
  _Cache() : super(directoryProvider: () async => throw StateError('unused'));
  final Map<String, EbookFulltext> _store = {};
  @override
  Future<EbookFulltext?> read(String bookId) async => _store[bookId];
  @override
  Future<void> save(EbookFulltext payload, String bookId) async => _store[bookId] = payload;
  @override
  Future<void> evict(String bookId) async => _store.remove(bookId);
}

/// Synthesizes at once, except from the held place: that waits for [gate].
class _Converter extends UnavailableEmbeddedConverter implements PositionedChapterConverter {
  final calls = <(int, int)>[];
  final gate = Completer<void>();

  @override
  Future<EbookFulltext> parse({required String inputPath, String jobId = ''}) async =>
      EbookFulltext.fromJson({
        'jobId': jobId,
        'bookTitle': 'The Lord of the Rings',
        'chapters': [
          for (var i = 0; i < 2; i++) {'index': i, 'name': 'Chapter $i', 'text': 'Text of chapter $i. ' * 20},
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
  Future<ConvertedChapterAudio> convertPositionedChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    required int textOffset,
    String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio,
  }) async {
    calls.add((chapterIndex, textOffset));
    if (textOffset == _held) await gate.future;
    final directory = Directory(outputPath)..createSync(recursive: true);
    final audio = File('${directory.path}/chapter-$chapterIndex-$textOffset.mp3')
      ..writeAsBytesSync([0x49, 0x44, 0x33, 1]);
    return ConvertedChapterAudio(
      chapterIndex: chapterIndex,
      path: audio.path,
      title: 'Chapter $chapterIndex',
      textOffset: textOffset,
    );
  }
}

Future<void> _until(WidgetTester t, bool Function() done) async {
  while (!done()) {
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
}

/// Opens the book, listens to it from the start until every chapter has audio, then asks to play
/// from the held place of chapter 1, whose synthesis waits.
Future<void> _playFromHere(
  WidgetTester t,
  Future<void> Function(_Converter converter, FakeAudioPlayerService player) check,
) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  await t.runAsync(() async {
    directory = await Directory.systemTemp.createTemp('play-from-here-loading-');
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
  SharedPreferences.setMockInitialValues({'library.books.v1': '[${book.encode()}]'});
  final prefs = await SharedPreferences.getInstance();
  final converter = _Converter();
  final player = FakeAudioPlayerService();
  final pending = <Future<void>>[];
  try {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          localFulltextCacheProvider.overrideWithValue(_Cache()),
          globalAudioPlayerProvider.overrideWithValue(player),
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
    final listenFrom = t.widget<InstantReaderView>(find.byType(InstantReaderView)).onListenFrom!;

    await t.runAsync(() async => pending.add(listenFrom(const ReaderListeningPosition(0, 0))));
    await _until(t, () => converter.calls.length == 2 && player.isPlaying);
    await t.runAsync(() => pending.first);

    await t.runAsync(() async => pending.add(listenFrom(const ReaderListeningPosition(1, _held))));
    await _until(t, () => converter.calls.contains((1, _held)));
    await check(converter, player);
  } finally {
    if (!converter.gate.isCompleted) converter.gate.complete();
    await t.runAsync(() async {
      await Future.wait(pending).timeout(const Duration(seconds: 5), onTimeout: () => const []);
    });
    await t.pumpWidget(const SizedBox.shrink());
    await player.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    await t.runAsync(() async => directory.delete(recursive: true));
  }
}

void main() {
  testWidgets(
    'Play from here plays nothing else while it waits, then starts at the held place',
    (t) async {
      await _playFromHere(t, (converter, player) async {
        expect(player.isPlaying, isFalse, reason: 'no other audio while the held sentence is synthesized');
        expect(player.wantsToPlay, isTrue, reason: 'the player is loading, so it offers pause');
        expect(
          player.chapters.map((c) => (c.index, c.textOffset)),
          isNot(contains((1, 0))),
          reason: 'an older file of the chapter does not cover the held place',
        );
        converter.gate.complete();
        await _until(t, () => player.isPlaying);
        final playing = player.chapters[player.currentIndexValue!];
        expect((playing.index, playing.textOffset), (1, _held));
      });
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    'pause while Play from here is loading keeps the player paused when the audio arrives',
    (t) async {
      await _playFromHere(t, (converter, player) async {
        await player.pause();
        expect(player.wantsToPlay, isFalse);
        converter.gate.complete();
        await _until(t, () => player.chapters.any((c) => c.textOffset == _held));
        for (var i = 0; i < 10; i++) {
          await t.pump();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
        expect(player.isPlaying, isFalse);
        expect(player.chapters[player.currentIndexValue!].textOffset, _held,
            reason: 'a later Play starts at the held place');
      });
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
