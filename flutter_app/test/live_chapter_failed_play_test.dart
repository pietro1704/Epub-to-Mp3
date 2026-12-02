import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/playback/audio_player_service.dart';
import 'package:flutter_app/services/playback/growing_chapter_audio_source.dart';

/// A live chapter whose synthesis died (for example the Activity that owned the
/// conversion was destroyed) answers every request with a failure, so the
/// platform player stays in ERROR and narration never advances. Play must ask
/// for a new conversion instead of replaying the dead source.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(AudioPlayerService, GrowingChapterAudioSource)> queued() async {
    final player = AudioPlayerService(
      player: AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      ),
    );
    final source = GrowingChapterAudioSource('/request-7');
    player.registerGrowingChapter(7, source);
    await player.setQueue([
      ChapterProgress(
        index: 7,
        name: 'Chapter7',
        status: 'running',
        downloadUrl: Uri(scheme: 'growing', path: source.requestId).toString(),
      ),
    ]);
    return (player, source);
  }

  test('play on a failed live chapter requests a new conversion', () async {
    final (player, source) = await queued();
    final requests = <int>[];
    player.onLiveChapterFailed = (chapter, position) async {
      requests.add(chapter);
    };
    source.fail(
      StateError('ACTIVITY_DESTROYED: Activity closed before the request'),
    );
    await player.play();
    expect(requests, [7]);
    await player.dispose();
  });

  test('a replaced source is not kept as a permanent failure', () async {
    final (player, source) = await queued();
    final requests = <int>[];
    player.onLiveChapterFailed = (chapter, position) async {
      requests.add(chapter);
    };
    source.fail(StateError('ACTIVITY_DESTROYED'));
    await player.play();
    // The new conversion registers a fresh source for the same chapter.
    player.registerGrowingChapter(7, GrowingChapterAudioSource('/request-8'));
    // The platform player is not available here: only the request matters.
    runZonedGuarded(() => unawaited(player.play()), (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(requests, [7], reason: 'the fresh source must not be re-requested');
  });
}
