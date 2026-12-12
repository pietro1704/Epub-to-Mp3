import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/resume_position_router.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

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

  group('ResumeStore × ResumePositionRouter wire-shape regression', () {
    test(
        'new save persists EPUB axis and restore round-trips to the original '
        'player position', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = ResumeStore(prefs);
      final router =
          ResumePositionRouter(playableChapters: sparseChapters);

      // User listened to playable position 2 (the third audible
      // chapter — EPUB-4).
      const userPlayableIdx = 2;
      const userPosition = 184.5;

      final epubIdx = router.saveValueForPlayerIndex(userPlayableIdx);
      expect(epubIdx, 4,
          reason: 'rewire must persist EPUB-axis, not player-axis');

      await store.saveBookPosition('book-uuid', epubIdx!, userPosition);

      // Verify the on-disk shape is just the EPUB-axis int + the
      // position double — no schema change vs the pre-rewire wire
      // format. ResumeStore is a tiny shim over SharedPreferences;
      // breaking the shape would cause a silent skip on next launch.
      expect(prefs.getInt('resume:book:book-uuid:chapter'), 4);
      expect(prefs.getDouble('resume:book:book-uuid:position'), userPosition);

      // Relaunch: load, route, and confirm we land where we left off.
      final saved = store.loadBookPosition('book-uuid');
      expect(saved, isNotNull);
      final target = router.restoreTarget(
        saved: saved,
        savedTextOffset: store.loadBookTextOffset('book-uuid'),
      );
      expect(target?.queueIndex, userPlayableIdx);
      expect(target?.positionSeconds, userPosition);
      expect(store.loadBookTextOffset('book-uuid'), 0);
    });

    test('missing save returns null without touching the router', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = ResumeStore(prefs);

      expect(store.loadBookPosition('book-uuid'), isNull);
    });
  });
}
