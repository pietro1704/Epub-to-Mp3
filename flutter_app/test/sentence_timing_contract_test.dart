// The shared `sentenceTiming` contract case through Flutter's own reader path
// (FulltextChapter.splitSentences and SyncEngine), backed by the converter-ffi
// library given in TTS_TEST_FFI_LIBRARY.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _span(SentenceSpan span) => {
  'id': span.id,
  'text': span.text,
  'startChar': span.startChar,
  'endChar': span.endChar,
};

Map<String, Object?> _chapterTiming(Map<String, dynamic> request) {
  final chapter = FulltextChapter(
    index: request['chapterIndex'] as int,
    text: request['text'] as String,
    segments: [
      for (final segment in (request['segments'] as List? ?? const []).cast<Map>())
        FulltextSegment(
          id: segment['id'] as String?,
          text: segment['text'] as String,
          startMs: segment['startMs'] as int?,
          endMs: segment['endMs'] as int?,
        ),
    ],
  );
  final textOffset = request['textOffset'] as int? ?? 0;
  final engine = SyncEngine(wpm: request['wpm'] as int? ?? 200)
    ..load(
      chapter,
      (request['durationSeconds'] as num? ?? 0).toDouble(),
      textOffset: textOffset,
    );
  addTearDown(engine.dispose);
  if (textOffset == 0) {
    expect(chapter.splitSentences().map(_span), engine.spans.map(_span));
  }
  return {
    'source': engine.source.name,
    'spans': engine.spans.map(_span).toList(),
    'timing': [
      for (final entry in engine.timing)
        {
          'id': entry.id,
          'startMs': entry.startMs,
          'endMs': entry.endMs,
          'sentenceId': entry.sentenceId,
        },
    ],
  };
}

void main() {
  final library = Platform.environment['TTS_TEST_FFI_LIBRARY'];

  test(
    "Flutter's sentences and timing match the sentenceTiming contract case",
    () {
      ConverterCoreJson.shared = ConverterCoreJson(DynamicLibrary.open(library!));
      addTearDown(() => ConverterCoreJson.shared = null);
      final contract = jsonDecode(
        File(
          '../crates/converter-core/tests/contracts/sentence_timing.json',
        ).readAsStringSync(),
      ) as Map;
      final chapters = ((contract['input'] as Map)['chapters'] as List)
          .cast<Map>()
          .map((chapter) => chapter.cast<String, dynamic>());
      expect(
        {'results': chapters.map(_chapterTiming).toList()},
        contract['expected'],
      );
    },
    skip: library == null
        ? 'Provide an explicitly built converter-ffi library'
        : false,
  );
}
