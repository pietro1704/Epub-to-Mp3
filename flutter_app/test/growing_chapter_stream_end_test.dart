// The platform player learns that a live chapter ended only from the HTTP response itself. A
// response without an end leaves it waiting until its read timeout, and it then asks for the
// whole chapter again from the first byte.

import 'dart:async';
import 'dart:io';

import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'support/mock_just_audio_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the live chapter response ends when synthesis ends', () async {
    // The binding fakes HTTP; this test talks to the real loopback proxy.
    HttpOverrides.global = null;
    final platform = MockJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    final directory = await Directory.systemTemp.createTemp('stream-end-test');
    final player = AudioPlayerService(
      player: AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      ),
    );
    final source = GrowingChapterAudioSource('/request-0');
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      source.complete();
      await player.dispose();
      await directory.delete(recursive: true);
    });
    final first = File('${directory.path}/chunk-0.mp3');
    await first.writeAsBytes(List.filled(8, 1));
    await source.append(0, first.path);
    player.registerGrowingChapter(0, source);
    await player.setQueue([
      ChapterProgress(
        index: 0,
        name: 'Chapter',
        status: 'running',
        downloadUrl: Uri(scheme: 'growing', path: source.requestId).toString(),
      ),
    ]);

    unawaited(player.play());
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final request = await client.getUrl(platform.loadedUris.last);
    final response = await request.close();
    final received = <int>[];
    final ended = response.forEach(received.addAll);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    source.complete();

    await ended.timeout(const Duration(seconds: 3));
    expect(received, List.filled(8, 1));
  });
}
