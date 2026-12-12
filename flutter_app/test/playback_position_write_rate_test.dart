import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/playback_resume_persistence.dart';
import 'package:flutter_app/features/playback/widget_playback_snapshot.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fake_audio_player_service.dart';

/// Counts what reaches the platform. Android rewrites the whole preferences
/// file on each write, so a write per position tick starves every other save.
class _CountingStore extends InMemorySharedPreferencesStore {
  _CountingStore() : super.empty();
  final writes = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add(key);
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingStore platform;
  late SharedPreferences preferences;
  late FakeAudioPlayerService player;

  setUp(() async {
    SharedPreferences.resetStatic();
    platform = _CountingStore();
    SharedPreferencesStorePlatform.instance = platform;
    preferences = await SharedPreferences.getInstance();
    player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(index: 0, name: 'First', status: 'completed'),
    ]);
    await player.play();
  });

  /// Two seconds of the position stream of a chapter that is still growing.
  Future<void> tick() async {
    for (var i = 1; i <= 120; i++) {
      await player.seek(Duration(milliseconds: i * 16), index: 0);
      await Future<void>.delayed(Duration.zero);
    }
  }

  int writesOf(String key) =>
      platform.writes.where((k) => k.endsWith(key)).length;

  test('position ticks do not queue one resume write each', () async {
    final persistence = PlaybackResumePersistence(
      player: player,
      preferences: preferences,
      bookId: () => 'book-a',
    );
    addTearDown(player.dispose);

    await tick();
    expect(writesOf('resume:book:book-a:position'), lessThanOrEqualTo(3));

    await player.pause();
    await persistence.dispose();
    expect(ResumeStore(preferences).loadBookPosition('book-a'), (
      chapter: 0,
      seconds: 1.92,
    ));
  });

  test('position ticks do not rewrite the widget snapshot each', () async {
    final handler = BackgroundAudioHandler(
      player,
      snapshotStore: WidgetPlaybackSnapshotStore(preferences),
    );
    addTearDown(handler.dispose);
    await handler.setMetadata(
      const BackgroundAudioMetadata(
        bookId: 'book-a',
        bookTitle: 'Book',
        chapterTitle: 'First',
        chapterIndex: 0,
      ),
    );
    platform.writes.clear();

    await tick();

    expect(writesOf(WidgetPlaybackSnapshotStore.key), lessThanOrEqualTo(3));

    await handler.pause();
    await Future<void>.delayed(Duration.zero);
    final saved = await WidgetPlaybackSnapshotStore(preferences).load();
    expect(saved.isPlaying, isFalse);
    expect(saved.position, 1.92);
  });
}
