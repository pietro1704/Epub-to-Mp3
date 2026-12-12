import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

class _AnchoredPlayer extends FakeAudioPlayerService {
  int? anchor;

  @override
  int? estimatedSourceOffsetAt(Duration mediaPosition) => anchor;
}

void main() {
  setUp(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });
  tearDown(() => ConverterCoreJson.shared = null);

  test(
    'PDF follow uses a streamed chunk anchor and retains the fallback',
    () async {
      const chapter = FulltextChapter(
        index: 1,
        text: 'The opening sentence is long. The next sentence is short.',
      );
      final player = _AnchoredPlayer()
        ..currentBookId = 'pdf'
        ..anchor = 36;
      addTearDown(player.dispose);
      await player.setQueue(const [
        ChapterProgress(index: 0, status: 'running'),
      ]);

      final positions = pdfNarrationPositions(player, 'pdf', [chapter]);
      final anchored = positions.first;
      await player.seek(const Duration(milliseconds: 100));
      expect((await anchored).textOffset, 36);

      player.anchor = null;
      final fallback = positions.first;
      await player.seek(const Duration(milliseconds: 100));
      expect((await fallback).textOffset, 0);
    },
  );
}
