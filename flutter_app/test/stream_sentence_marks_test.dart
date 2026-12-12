import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

class _MarkedConverter extends FakeConverterCoreJson {
  @override
  ChunkAnchor? chunkAnchor(Uint8List tag) => const ChunkAnchor(
    sourceOffset: 0,
    sourceLength: 100,
    marks: [ChunkMark(sourceOffset: 20, audioStart: 0.24)],
  );
}

class _AnchoredPlayer extends FakeAudioPlayerService {
  int? anchor;

  @override
  Uri currentAudioUri = Uri.parse('http://127.0.0.1/live.mp3');

  @override
  int? estimatedSourceOffsetAt(Duration mediaPosition) => anchor;
}

void main() {
  // Sentences and follow-narration page turns come from converter-core.
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  test('reads the sentence marks of the anchor', () {
    final anchor = ChunkAnchor.fromJson({
      'version': 1,
      'sourceOffset': 42,
      'sourceLength': 30,
      'marks': [
        {'sourceOffset': 55, 'audioStart': 2.31},
        {'sourceOffset': 60, 'audioStart': 3},
      ],
    });
    expect(anchor?.marks.map((mark) => mark.sourceOffset), [55, 60]);
    expect(anchor?.marks.map((mark) => mark.audioStart), [2.31, 3.0]);
  });

  test('an invalid mark list keeps the anchor without marks', () {
    for (final marks in [
      'text',
      [
        {'sourceOffset': 42, 'audioStart': 1},
      ],
      [
        {'sourceOffset': 72, 'audioStart': 1},
      ],
      [
        {'sourceOffset': 55, 'audioStart': 2},
        {'sourceOffset': 60, 'audioStart': 1},
      ],
    ]) {
      final anchor = ChunkAnchor.fromJson({
        'version': 1,
        'sourceOffset': 42,
        'sourceLength': 30,
        'marks': marks,
      });
      expect(anchor?.sourceOffset, 42, reason: '$marks');
      expect(anchor?.marks, isEmpty, reason: '$marks');
    }
  });

  test('the stream estimate passes through the sentence marks', () async {
    ConverterCoreJson.shared = _MarkedConverter();
    addTearDown(() => ConverterCoreJson.shared = null);
    final directory = await Directory.systemTemp.createTemp('marks-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/chunk.mp3');
    await file.writeAsBytes([
      0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, // ID3 padding
      ...File('../tests/fixtures/audio/mono-24000-48k.mp3').readAsBytesSync(),
    ]);
    final live = GrowingChapterAudioSource('marks');
    await live.append(0, file.path);
    // The chunk lasts 0.312 s; the second sentence starts at 0.24 s.
    expect(live.sourceOffsetAt(const Duration(milliseconds: 120)), 10);
    expect(live.sourceOffsetAt(const Duration(milliseconds: 240)), 20);
    expect(live.sourceOffsetAt(const Duration(milliseconds: 276)), 60);
  });

  for (final (name, text) in [
    (
      'the EPUB highlight follows the anchored sentence',
      'The first sentence opens the page. The second one follows it. '
          'The third sentence closes the paragraph.',
    ),
    (
      'the EPUB highlight follows a chunk across a heading and paragraphs',
      'Chapter 1.\nThe second one follows it.\n\n'
          'The third sentence closes the chapter.',
    ),
  ]) {
    testWidgets(name, (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fulltext = EbookFulltext.fromJson({
        'jobId': 'j',
        'bookTitle': 'T',
        'bookAuthor': 'A',
        'chapters': [
          {'index': 0, 'name': 'Chapter', 'text': text},
        ],
      });
      final player = _AnchoredPlayer()
        ..currentBookId = 'book'
        ..duration = const Duration(seconds: 30)
        ..anchor = text.indexOf('third');
      addTearDown(player.dispose);
      await player.setQueue(const [
        ChapterProgress(index: 0, status: 'running'),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: InstantReaderView(
              bookId: 'book',
              fulltext: fulltext,
              player: player,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await player.play();
      await player.seek(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final sentences = fulltext.chapters.first.splitSentences();
      String? shown() => tester
          .widget<ReaderView>(find.byType(ReaderView).first)
          .currentSentenceId;
      expect(shown(), sentences[2].id);

      player.anchor = text.indexOf('second');
      await player.seek(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(shown(), sentences[1].id);
    });
  }
}
