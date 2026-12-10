import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/services/playback/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

/// Records what crosses into converter-core.
class _RecordingCore extends FakeConverterCoreJson {
  final requests = <Map<String, dynamic>>[];

  @override
  Map<String, dynamic>? sentenceTiming(Map<String, dynamic> request) {
    requests.add(request);
    return super.sentenceTiming(request);
  }
}

void main() {
  late _RecordingCore core;
  setUp(() => ConverterCoreJson.shared = core = _RecordingCore());
  tearDown(() => ConverterCoreJson.shared = null);

  test('load asks converter-core for the spans and timing of the chapter', () {
    final chapter = FulltextChapter(
      index: 3,
      text: 'One sentence. Two sentence! Three.',
      segments: const [
        FulltextSegment(id: 'a', text: 'One sentence.', startMs: 0, endMs: 900),
      ],
    );
    final engine = SyncEngine(wpm: 160)
      ..load(chapter, 6.0, textOffset: 2);
    addTearDown(engine.dispose);

    expect(core.requests.single, {
      'chapterIndex': 3,
      'text': 'One sentence. Two sentence! Three.',
      'textOffset': 2,
      'durationSeconds': 6.0,
      'wpm': 160,
      'segments': [
        {'id': 'a', 'text': 'One sentence.', 'startMs': 0, 'endMs': 900},
      ],
    });
    expect(engine.source, TimingSource.segments);
    expect(engine.timing.single.sentenceId, '3:0');
  });

  test('splitSentences asks converter-core once per chapter', () {
    final chapter = FulltextChapter(index: 1, text: 'Hello world. Two!');
    final spans = chapter.splitSentences();
    expect(chapter.splitSentences(), same(spans));
    expect(core.requests.single, {'chapterIndex': 1, 'text': 'Hello world. Two!'});
    expect(spans.map((span) => span.id), ['1:0', '1:1']);
  });

  test('without the converter library there are no sentences to highlight', () {
    ConverterCoreJson.shared = null;
    if (ConverterCoreJson.available) return;
    final engine = SyncEngine()
      ..load(const FulltextChapter(index: 0, text: 'One. Two.'), 5.0);
    addTearDown(engine.dispose);
    expect(engine.spans, isEmpty);
    expect(engine.update(1), isNull);
  });

  test('update emits the reader sentence of a segment', () async {
    final chapter = FulltextChapter(
      index: 0,
      text: 'One sentence. Two sentence!',
      segments: const [
        FulltextSegment(id: 'seg-b', text: 'Two sentence!', startMs: 1000, endMs: 2000),
        FulltextSegment(id: 'seg-a', text: 'One sentence.', startMs: 0, endMs: 1000),
      ],
    );
    final engine = SyncEngine()..load(chapter, 0);
    final ids = <String?>[];
    final sub = engine.currentSentence.listen(ids.add);

    expect(engine.update(0.5), '0:0');
    expect(engine.update(1.5), '0:1');
    expect(engine.update(2.5), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    engine.dispose();
    expect(ids, ['0:0', '0:1', null]);
  });

  test('load + update walks the estimate and emits sentence ids', () async {
    final chapter = FulltextChapter(
      index: 0,
      text: 'One sentence. Two sentence! Three.',
    );
    final engine = SyncEngine(wpm: 200);
    engine.load(chapter, 6.0);
    final ids = <String?>[];
    final sub = engine.currentSentence.listen(ids.add);

    engine.update(0.5);
    engine.update(3.0);
    engine.update(5.5);
    engine.update(7.0);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sub.cancel();
    engine.dispose();

    expect(engine.source, TimingSource.wpmEstimate);
    expect(ids, ['0:0', '0:1', '0:2', null]);
  });

  test('empty chapter -> empty timing', () {
    final engine = SyncEngine();
    engine.load(const FulltextChapter(index: 0, text: ''), 5.0);
    expect(engine.timing, isEmpty);
    expect(engine.source, TimingSource.empty);
  });
}
