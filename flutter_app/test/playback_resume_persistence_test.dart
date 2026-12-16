import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_app/models/job_snapshot.dart';

import 'support/fake_audio_player_service.dart';

import 'package:flutter_app/features/playback/playback_resume_persistence.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('provider disposal saves without reading a disposed ref', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(index: 0, name: 'First', status: 'completed'),
    ]);
    await player.seek(const Duration(seconds: 19), index: 0);
    final container = ProviderContainer(
      overrides: [
        sharedPrefsProvider.overrideWithValue(preferences),
        globalAudioPlayerProvider.overrideWithValue(player),
      ],
    );
    container.read(currentlyPlayingBookIdProvider.notifier).state = 'book-a';
    container.read(playbackResumePersistenceProvider);
    container.read(currentlyPlayingBookIdProvider.notifier).state = 'book-b';

    container.dispose();
    await Future<void>.delayed(Duration.zero);

    expect(ResumeStore(preferences).loadBookPosition('book-a'), isNull);
    expect(ResumeStore(preferences).loadBookPosition('book-b'), (
      chapter: 0,
      seconds: 19.0,
    ));
    await player.dispose();
  });

  test('backgrounding saves position even when playback is paused', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(index: 0, name: 'First', status: 'completed'),
    ]);
    await player.seek(const Duration(seconds: 23), index: 0);
    final persistence = PlaybackResumePersistence(
      player: player,
      preferences: preferences,
      bookId: () => 'book-a',
    );
    addTearDown(player.dispose);
    addTearDown(persistence.dispose);

    await persistence.save();
    expect(ResumeStore(preferences).loadBookPosition('book-a'), isNull);
    persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);

    expect(ResumeStore(preferences).loadBookPosition('book-a'), (
      chapter: 0,
      seconds: 23.0,
    ));
  });

  test('queued saves retain the position of their original book', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(index: 0, name: 'First', status: 'completed'),
      ChapterProgress(index: 1, name: 'Second', status: 'completed'),
    ]);
    await player.seek(const Duration(seconds: 37), index: 0);
    var bookId = 'book-a';
    final persistence = PlaybackResumePersistence(
      player: player,
      preferences: preferences,
      bookId: () => bookId,
    );
    addTearDown(player.dispose);
    addTearDown(persistence.dispose);

    final first = persistence.save(force: true);
    final queued = persistence.save(force: true);
    bookId = 'book-b';
    await player.seek(const Duration(seconds: 120), index: 1);
    final latest = persistence.save(force: true);
    await Future.wait([first, queued, latest]);

    expect(ResumeStore(preferences).loadBookPosition('book-a'), (
      chapter: 0,
      seconds: 37.0,
    ));
    expect(ResumeStore(preferences).loadBookPosition('book-b'), (
      chapter: 1,
      seconds: 120.0,
    ));
  });

  test(
    'a newly opened book never takes the position of the queued book',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final player = FakeAudioPlayerService();
      await player.setQueue(const [
        ChapterProgress(index: 0, name: 'Page 1', status: 'completed'),
        ChapterProgress(index: 1, name: 'Page 2', status: 'completed'),
        ChapterProgress(index: 2, name: 'Page 3', status: 'completed'),
      ]);
      player.currentBookId = 'pdf';
      await player.seek(const Duration(seconds: 3), index: 2);
      final persistence = PlaybackResumePersistence(
        player: player,
        preferences: preferences,
        bookId: () => 'epub',
      );
      addTearDown(player.dispose);
      addTearDown(persistence.dispose);

      persistence.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await Future<void>.delayed(Duration.zero);

      expect(ResumeStore(preferences).loadBookPosition('epub'), isNull);
      expect(ResumeStore(preferences).loadBookPosition('pdf'), (
        chapter: 2,
        seconds: 3.0,
      ));
    },
  );

  test('saves the chapter number, not its place in a partial queue', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(index: 4, name: 'Five', status: 'completed'),
      ChapterProgress(index: 5, name: 'Six', status: 'completed'),
    ]);
    await player.seek(const Duration(seconds: 8), index: 1);
    final persistence = PlaybackResumePersistence(
      player: player,
      preferences: preferences,
      bookId: () => 'book',
    );
    addTearDown(player.dispose);
    addTearDown(persistence.dispose);

    await persistence.save(force: true);

    expect(ResumeStore(preferences).loadBookPosition('book'), (
      chapter: 5,
      seconds: 8.0,
    ));
  });

  test('persists the active playback chapter and position', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService();
    await player.setQueue(const [
      ChapterProgress(
        index: 0,
        name: 'Chapter 1',
        status: 'completed',
        downloadUrl: '/tmp/chapter.mp3',
      ),
    ]);
    final persistence = PlaybackResumePersistence(
      player: player,
      preferences: preferences,
      bookId: () => 'book-1',
    );

    await player.play();
    await player.seek(const Duration(seconds: 37), index: 0);
    await persistence.save();

    expect(ResumeStore(preferences).loadBookPosition('book-1'), (
      chapter: 0,
      seconds: 37.0,
    ));

    await persistence.dispose();
    await player.dispose();
  });

  group('a rebuilt queue that was not restored yet', () {
    const chapters = [
      ChapterProgress(index: 1, name: 'One', status: 'completed'),
      ChapterProgress(index: 2, name: 'Two', status: 'completed'),
      ChapterProgress(index: 3, name: 'Three', status: 'completed'),
      ChapterProgress(index: 4, name: 'Four', status: 'completed'),
    ];

    Future<
      ({
        SharedPreferences preferences,
        FakeAudioPlayerService player,
        PlaybackResumePersistence persistence,
      })
    >
    mounted() async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await ResumeStore(preferences).saveBookPosition('book-a', 4, 300.0);
      final player = FakeAudioPlayerService();
      await player.setQueue(chapters);
      final persistence = PlaybackResumePersistence(
        player: player,
        preferences: preferences,
        bookId: () => 'book-a',
      );
      addTearDown(player.dispose);
      return (
        preferences: preferences,
        player: player,
        persistence: persistence,
      );
    }

    test('backgrounding keeps the saved listening place', () async {
      final m = await mounted();
      addTearDown(m.persistence.dispose);

      m.persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);

      expect(ResumeStore(m.preferences).loadBookPosition('book-a'), (
        chapter: 4,
        seconds: 300.0,
      ));
    });

    test('closing the persistence keeps the saved listening place', () async {
      final m = await mounted();

      await m.persistence.dispose();

      expect(ResumeStore(m.preferences).loadBookPosition('book-a'), (
        chapter: 4,
        seconds: 300.0,
      ));
    });

    test('a pause that was never played keeps it too', () async {
      final m = await mounted();
      addTearDown(m.persistence.dispose);

      await m.player.pause();
      await Future<void>.delayed(Duration.zero);

      expect(ResumeStore(m.preferences).loadBookPosition('book-a'), (
        chapter: 4,
        seconds: 300.0,
      ));
    });

    test('once the saved place is restored a forced save writes', () async {
      final m = await mounted();
      addTearDown(m.persistence.dispose);

      await m.player.seek(const Duration(seconds: 300), index: 3);
      await m.player.seek(const Duration(seconds: 12), index: 0);
      m.persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);

      expect(ResumeStore(m.preferences).loadBookPosition('book-a'), (
        chapter: 1,
        seconds: 12.0,
      ));
    });

    test('after real playback a forced save at the start writes', () async {
      final m = await mounted();
      addTearDown(m.persistence.dispose);

      await m.player.play();
      m.player.tick(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      await m.player.seek(Duration.zero, index: 0);
      m.persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);

      expect(ResumeStore(m.preferences).loadBookPosition('book-a'), (
        chapter: 1,
        seconds: 0.0,
      ));
    });
  });
}
