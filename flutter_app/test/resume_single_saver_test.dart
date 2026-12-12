import 'dart:io';

import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Two writers of `resume:book:*` fought over the moved-after-pause flag (card
/// PERF-FLUTTER-POSITION-RESUME-IN-RUST): the 1 s `PlaybackResumePersistence` saves what was
/// heard, a 5 s timer of the playback session saved without it.
void main() {
  test('a save without heardAt at 2x speed flags the listener as moved', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ResumeStore(await SharedPreferences.getInstance());
    await store.saveBookPosition('b', 1, 10, heardAt: DateTime(2026));
    // Playing at 2x for five seconds: the position is ten seconds further.
    await store.saveBookPosition('b', 1, 20);
    expect(store.loadBookMovedAfterPause('b'), isTrue);
  });

  test('the playback session leaves resume saving to PlaybackResumePersistence', () {
    final source = File('lib/features/playback/book_playback_session.dart').readAsStringSync();
    expect(source, isNot(contains('saveBookPosition(')));
    expect(source, isNot(contains('Timer.periodic')));
  });
}
