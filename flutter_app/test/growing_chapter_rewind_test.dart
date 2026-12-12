// Rewinding while a chapter is still being synthesized stays inside the audio that already
// exists, like the Apple player: no new conversion, and the same position axis.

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

  late MockJustAudioPlatform platform;
  late Directory directory;
  late AudioPlayer native;
  late AudioPlayerService player;
  late GrowingChapterAudioSource source;
  final restarts = <Duration>[];

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 800));

  Future<String> chunk(int index) async {
    final file = File('${directory.path}/chunk-$index.mp3');
    await file.writeAsBytes(List.filled(8, index + 1));
    return file.path;
  }

  setUp(() async {
    platform = MockJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    directory = await Directory.systemTemp.createTemp('rewind-test');
    native = AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
    player = AudioPlayerService(player: native);
    restarts.clear();
    player.onSkipOutsideCache = (_, target) async {
      restarts.add(target);
      return true;
    };
    source = GrowingChapterAudioSource('/request-0');
    await source.append(0, await chunk(0));
    await source.append(1, await chunk(1));
    player.registerGrowingChapter(0, source);
    await player.setQueue([
      ChapterProgress(
        index: 0,
        name: 'Chapter',
        status: 'running',
        downloadUrl: Uri(scheme: 'growing', path: source.requestId).toString(),
      ),
    ]);
    await native.seek(const Duration(seconds: 25));
  });

  tearDown(() async {
    source.complete();
    await player.dispose();
    await directory.delete(recursive: true);
  });

  test('rewind during synthesis lands 15 s back without restarting', () async {
    player.skipBackward(seconds: 15);
    await settle();

    expect(restarts, isEmpty);
    expect(native.position.inMilliseconds, closeTo(10000, 1000));
    final playing = native.sequence.single as UriAudioSource;
    expect(await File.fromUri(playing.uri).readAsBytes(), [
      ...List.filled(8, 1),
      ...List.filled(8, 2),
    ], reason: 'the seekable audio holds exactly what was produced');
  });

  test('a seek bar rewind does not wait for the synthesis to finish', () async {
    await player
        .seek(const Duration(seconds: 4))
        .timeout(const Duration(seconds: 2));

    expect(native.position, const Duration(seconds: 4));
  });

  test(
    'playback that reaches the end of the copy goes on with newer audio',
    () async {
      player.skipBackward(seconds: 15);
      await settle();
      await source.append(2, await chunk(2));

      platform.finishItem();
      await settle();

      final playing = native.sequence.single as UriAudioSource;
      expect((await File.fromUri(playing.uri).readAsBytes()).length, 24);
      expect(native.position, MockJustAudioPlatform.itemDuration);
    },
  );

  test('the finished chapter replaces the produced audio in place', () async {
    player.skipBackward(seconds: 15);
    await settle();
    final finished = await chunk(2);

    source.complete(completedPath: finished);
    await settle();

    expect((native.sequence.single as UriAudioSource).uri, Uri.file(finished));
    expect(native.position.inMilliseconds, closeTo(10000, 1000));
  });

  // A8 log (2026-11-29): the platform player asked for the live stream again
  // ("request start=null") and the position fell from 104170 ms to 1 ms.
  test('a reload of the live stream keeps the listening position', () async {
    await source.request();
    await source.request();
    await settle();

    expect(native.sequence.single, isA<UriAudioSource>());
    expect(native.position.inMilliseconds, closeTo(25000, 1000));
    expect(restarts, isEmpty);
  });

  test('a reload after the synthesis ended keeps the position too', () async {
    await source.request();
    source.complete();
    await source.request();
    await settle();

    expect(native.sequence.single, isA<UriAudioSource>());
    expect(native.position.inMilliseconds, closeTo(25000, 1000));
  });

  test('the first request of a stream leaves it playing live', () async {
    await source.request();
    await settle();

    expect(
      (native.sequence.single as LiveChapterAudioSource).live,
      same(source),
    );
  });

  // A8 (2026-11-29): the appended chapter was not ready, so the seek into it did not answer.
  // The queue waited for the seek and the synthesis waited for the queue: silence for good.
  test('appending the next chapter does not wait for it to be ready', () async {
    source.complete(completedPath: await chunk(2));
    unawaited(player.play());
    await settle();
    platform.finishItem();
    await settle();
    final next = GrowingChapterAudioSource('/request-1');
    await next.append(0, await chunk(3));
    player.registerGrowingChapter(1, next);
    final gate = platform.seekGate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
      next.complete();
    });

    await player
        .setQueue([
          ...player.chapters,
          ChapterProgress(
            index: 1,
            name: 'Next',
            status: 'running',
            downloadUrl: Uri(
              scheme: 'growing',
              path: next.requestId,
            ).toString(),
          ),
        ])
        .timeout(const Duration(seconds: 2));

    await settle();
    expect(native.currentIndex, 1);
  });
}
