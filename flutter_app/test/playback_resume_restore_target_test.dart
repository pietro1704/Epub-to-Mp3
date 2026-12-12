import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/resume_position_router.dart';
import 'package:flutter_app/features/playback/resume_restoration_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

ChapterProgress _audio(int index, {int? textOffset}) => ChapterProgress(
  index: index,
  name: 'Ch$index',
  status: 'completed',
  downloadUrl: 'u$index',
  textOffset: textOffset,
);

void main() {
  setUp(() => FakeConverterCoreJson.install());
  tearDown(() => ConverterCoreJson.shared = null);

  group('playback resume through converter-core restore_target', () {
    final sparse = [_audio(0), _audio(2), _audio(4)];

    test('same chapter and same start: the saved time, exact', () {
      final target = ResumePositionRouter(playableChapters: sparse).restoreTarget(
        saved: (chapter: 4, seconds: 184.5), savedTextOffset: 0,
      );
      expect(target?.queueIndex, 2);
      expect(target?.positionSeconds, 184.5);
      expect(target?.exact, isTrue);
    });

    test('the chapter audio now starts elsewhere: time 0, never the old clock', () {
      final router = ResumePositionRouter(
        playableChapters: [_audio(0), _audio(2), _audio(4, textOffset: 500)],
      );
      final target = router.restoreTarget(
        saved: (chapter: 4, seconds: 184.5), savedTextOffset: 0,
      );
      expect(target?.queueIndex, 2);
      expect(target?.positionSeconds, 0);
      expect(target?.exact, isFalse);
    });

    test('a chapter without audio in the queue is never replaced by another', () {
      final target = ResumePositionRouter(playableChapters: sparse).restoreTarget(
        saved: (chapter: 3, seconds: 10), savedTextOffset: 0,
      );
      expect(target, isNull);
    });

    test('a save from before the offset was recorded matches the queued start', () {
      final router = ResumePositionRouter(
        playableChapters: [_audio(0), _audio(2, textOffset: 300)],
      );
      final target = router.restoreTarget(
        saved: (chapter: 2, seconds: 7), savedTextOffset: null,
      );
      expect(target?.queueIndex, 1);
      expect(target?.positionSeconds, 7);
    });

    test('never listened: the reader chapter, else the first, paused at 0', () {
      final router = ResumePositionRouter(playableChapters: sparse);
      expect(router.restoreTarget(saved: null, readerChapterIndex: 2)?.queueIndex, 1);
      expect(router.restoreTarget(saved: null, readerChapterIndex: 9)?.queueIndex, 0);
      expect(router.restoreTarget(saved: null)?.positionSeconds, 0);
    });

    test('the guard latches after the first resolved target', () {
      final guard = ResumeRestorationGuard();
      final early = ResumePositionRouter(playableChapters: [_audio(0)]);
      const saved = (chapter: 4, seconds: 9.0);
      expect(guard.resolve(() => early.restoreTarget(saved: saved, savedTextOffset: 0)), isNull);
      expect(guard.hasRestored, isFalse);

      final later = ResumePositionRouter(playableChapters: [_audio(0), _audio(4)]);
      expect(guard.resolve(() => later.restoreTarget(saved: saved, savedTextOffset: 0))?.queueIndex, 1);
      expect(guard.hasRestored, isTrue);
      expect(guard.resolve(() => later.restoreTarget(saved: saved, savedTextOffset: 0)), isNull);
    });
  });
}
