import 'package:flutter_app/features/playback/playback_start_chapter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Play starts at the chapter the reader shows, then its last one', () {
    expect(playbackStartChapter(shown: 5, lastDisplayed: 4, saved: 3), 5);
    expect(playbackStartChapter(shown: null, lastDisplayed: 4, saved: 3), 4);
    expect(playbackStartChapter(shown: null, lastDisplayed: null, saved: 3), 3);
    expect(
      playbackStartChapter(shown: null, lastDisplayed: null, saved: null),
      0,
    );
  });

  test('the automatic start on open resumes the saved listening chapter', () {
    // Listened in chapter 3, browsed to chapter 5, closed the app (iPhone: restores chapter 3).
    expect(
      playbackStartChapter(
        shown: null,
        lastDisplayed: 5,
        saved: 3,
        fromSavedPlace: true,
      ),
      3,
    );
    expect(
      playbackStartChapter(
        shown: 5,
        lastDisplayed: 5,
        saved: 3,
        fromSavedPlace: true,
      ),
      3,
    );
  });

  test('the automatic start without a saved place falls back as before', () {
    expect(
      playbackStartChapter(
        shown: null,
        lastDisplayed: 5,
        saved: null,
        fromSavedPlace: true,
      ),
      5,
    );
  });
}
