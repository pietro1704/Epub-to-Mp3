import 'support/fake_converter_core_json.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_audio_player_service.dart';

// A8 proof (v0.16.0): a PDF opened with audio already playing, before its text was
// parsed, never followed the narration (audio on page 3, screen on page 1 for 12 s).
// The follow stream read the book once and stayed empty when it was not there yet.
void main() {
  setUpAll(FakeConverterCoreJson.install);
  test(
    'narration is followed once the book is parsed after the reader opened',
    () async {
      final player = FakeAudioPlayerService()
        ..currentBookId = 'book'
        ..duration = const Duration(seconds: 5);
      await player.setQueue(const [
        ChapterProgress(index: 0),
        ChapterProgress(index: 1),
      ]);
      final book = EbookFulltext(
        jobId: 'j',
        chapters: [
          FulltextChapter(index: 0, text: 'Primeira pagina do livro de teste.'),
          FulltextChapter(index: 1, text: 'Segunda pagina do livro de teste.'),
        ],
      );
      var parsed = false;
      final positions = pdfFollowPositions(
        player,
        'book',
        () async => parsed ? book : null,
      ).toList();

      await player.seek(const Duration(seconds: 1));
      parsed = true;
      await player.seek(const Duration(seconds: 2));
      await player.seek(const Duration(seconds: 3));
      await player.dispose();

      expect(await positions, isNotEmpty);
    },
  );
}
