import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'support/mock_just_audio_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cancelling an active live chapter stops playback and moves MediaSession to idle',
    () async {
      final platform = MockJustAudioPlatform();
      JustAudioPlatform.instance = platform;
      final player = AudioPlayerService(
        player: AudioPlayer(
          handleInterruptions: false,
          handleAudioSessionActivation: false,
        ),
      );
      final handler = BackgroundAudioHandler(player);
      addTearDown(handler.dispose);

      final source = GrowingChapterAudioSource('/live-cancel-1');
      player.registerGrowingChapter(0, source);
      await player.setQueue([
        ChapterProgress(
          index: 0,
          name: 'Chapter 1',
          status: 'running',
          downloadUrl: Uri(scheme: 'growing', path: source.requestId).toString(),
        ),
      ]);
      unawaited(player.play());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(player.phase, PlaybackPhase.playing);
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );

      source.fail(StateError('Chapter stream cancelled'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(player.phase, PlaybackPhase.idle);
      expect(player.isPlaying, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );

      // Explicit retry on the same chapter still triggers reconversion.
      final retried = <int>[];
      player.onLiveChapterFailed = (chapter, _) async => retried.add(chapter);
      await player.play();
      expect(retried, [0]);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'live chapter loopback server answers 410 Gone once the stream failed',
    () async {
      HttpOverrides.global = null;
      final platform = MockJustAudioPlatform();
      JustAudioPlatform.instance = platform;
      final player = AudioPlayerService(
        player: AudioPlayer(
          handleInterruptions: false,
          handleAudioSessionActivation: false,
        ),
      );
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await player.dispose();
      });

      final source = GrowingChapterAudioSource('/live-gone-1');
      player.registerGrowingChapter(0, source);
      await player.setQueue([
        ChapterProgress(
          index: 0,
          name: 'Chapter 1',
          status: 'running',
          downloadUrl: Uri(scheme: 'growing', path: source.requestId).toString(),
        ),
      ]);
      await player.raw.load();
      source.fail(StateError('Chapter stream cancelled'));

      final request = await client.getUrl(platform.loadedUris.last);
      final response = await request.close();
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.gone);
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
