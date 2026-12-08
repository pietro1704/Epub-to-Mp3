import 'support/fake_converter_core_json.dart';

import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/services/playback/chapter_duration_estimate.dart';
import 'package:flutter_app/services/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_audio_player_service.dart';

// A8 log (2026-11-29), chapter still being synthesized after "play from here":
// status=running offset=610 chars=2350 pos=80.681 dur=0.0 result=null
// The player cannot measure that stream, so nothing was highlighted, and the
// highlight of the previous page stayed while the next one was already playing.
void main() {
  setUpAll(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });
  tearDownAll(() => ConverterCoreJson.shared = null);

  final text = List.generate(
    20,
    (i) => 'Sentence number ${100 + i} of this page.',
  ).join(' ');
  final book = EbookFulltext(
    jobId: 'j',
    chapters: [
      FulltextChapter(index: 0, text: text),
      FulltextChapter(index: 1, text: text),
    ],
  );

  Future<int?> followedOffset(
    ChapterProgress audio, {
    required int seconds,
    int chapter = 0,
  }) async {
    final player = FakeAudioPlayerService()
      ..currentBookId = 'book'
      ..duration = Duration.zero;
    await player.setQueue([audio]);
    final positions = pdfFollowPositions(
      player,
      'book',
      () async => book,
    ).toList();
    await pumpEventQueue();
    await player.seek(Duration(seconds: seconds));
    await pumpEventQueue();
    await player.dispose();
    final seen = await positions;
    if (seen.isEmpty) return null;
    expect(seen.last.chapterIndex, chapter);
    return seen.last.textOffset;
  }

  test(
    'audio still being synthesized is followed from its first sentence',
    () async {
      final start = book.chapters[0].splitSentences()[8].startChar;
      expect(
        await followedOffset(
          ChapterProgress(
            index: 0,
            status: 'running',
            chars: text.length,
            textOffset: start,
          ),
          seconds: 1,
        ),
        start,
      );
    },
  );

  test('the estimate advances through the text left to narrate', () async {
    final spans = book.chapters[0].splitSentences();
    final start = spans[8].startChar;
    // Half of the remaining chapter duration estimated by converter-core.
    final seconds =
        (estimateChapterDurationSeconds(text: text, textOffset: start) / 2)
            .round();
    final offset = await followedOffset(
      ChapterProgress(
        index: 0,
        status: 'running',
        chars: text.length,
        textOffset: start,
      ),
      seconds: seconds,
    );
    expect(offset, inInclusiveRange(spans[12].startChar, spans[15].startChar));
  });

  test(
    'the next streaming chapter moves the position to its own page',
    () async {
      expect(
        await followedOffset(
          ChapterProgress(index: 1, status: 'running', chars: text.length),
          seconds: 1,
          chapter: 1,
        ),
        0,
      );
    },
  );

  test(
    'a just completed stream without a duration is still followed',
    () async {
      expect(
        await followedOffset(
          ChapterProgress(index: 0, status: 'completed', chars: text.length),
          seconds: 1,
        ),
        0,
      );
    },
  );
}
