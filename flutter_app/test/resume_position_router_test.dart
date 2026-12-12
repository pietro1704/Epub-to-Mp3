import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/resume_position_router.dart';

void main() {
  group('ResumePositionRouter', () {
    final sparseChapters = <ChapterProgress>[
      ChapterProgress(
          index: 0, name: 'Ch1', status: 'completed', downloadUrl: 'a'),
      ChapterProgress(index: 1, name: 'Ch2', status: 'pending'),
      ChapterProgress(
          index: 2, name: 'Ch3', status: 'completed', downloadUrl: 'b'),
      ChapterProgress(index: 3, name: 'Ch4', status: 'skipped'),
      ChapterProgress(
          index: 4, name: 'Ch5', status: 'completed', downloadUrl: 'c'),
    ];

    // Most books in the wild — no skipped chapters.
    final linearChapters = <ChapterProgress>[
      ChapterProgress(
          index: 0, name: 'Ch1', status: 'completed', downloadUrl: 'a'),
      ChapterProgress(
          index: 1, name: 'Ch2', status: 'completed', downloadUrl: 'b'),
      ChapterProgress(
          index: 2, name: 'Ch3', status: 'completed', downloadUrl: 'c'),
    ];

    test('save: player index 2 in sparse layout serialises EPUB index 4', () {
      final router = ResumePositionRouter(playableChapters: sparseChapters);

      expect(router.saveValueForPlayerIndex(2), 4);
      expect(router.saveValueForPlayerIndex(0), 0);
      expect(router.saveValueForPlayerIndex(1), 2);
    });

    test('linear book: save is the chapter\'s own number', () {
      final router = ResumePositionRouter(playableChapters: linearChapters);

      for (var i = 0; i < linearChapters.length; i++) {
        final saved = router.saveValueForPlayerIndex(i);
        expect(saved, linearChapters[i].index);
      }
    });
  });
}
