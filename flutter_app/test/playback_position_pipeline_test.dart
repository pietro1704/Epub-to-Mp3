import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/playback_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

/// Counts the duration-estimate FFI calls the playback pipeline makes.
class _CountingCore extends FakeConverterCoreJson {
  int estimateCalls = 0;

  @override
  Map<String, dynamic> chapterDurationEstimates(Map<String, dynamic> request) {
    estimateCalls++;
    return super.chapterDurationEstimates(request);
  }
}

const _streaming = [
  ChapterProgress(index: 0, name: 'One', status: 'running', chars: 90000),
  ChapterProgress(index: 1, name: 'Two', status: 'pending', chars: 4000),
];

void main() {
  late _CountingCore core;
  late FakeAudioPlayerService player;
  late PlaybackCoordinator coordinator;
  late BackgroundAudioHandler handler;
  late List<PlaybackSnapshot> snapshots;
  late List<PlaybackState> mediaSessionStates;
  late List<StreamSubscription<Object?>> subscriptions;

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() async {
    core = _CountingCore();
    ConverterCoreJson.shared = core;
    player = FakeAudioPlayerService()..currentBookId = 'book-1';
    await player.setQueue(_streaming);
    coordinator = PlaybackCoordinator(player);
    handler = BackgroundAudioHandler(player);
    await handler.setMetadata(
      const BackgroundAudioMetadata(
        bookId: 'book-1',
        bookTitle: 'Book',
        chapterTitle: 'One',
        chapterIndex: 0,
      ),
    );
    await player.play();
    await settle();
    snapshots = [];
    mediaSessionStates = [];
    subscriptions = [
      coordinator.stream.listen(snapshots.add),
      handler.playbackState.skip(1).listen(mediaSessionStates.add),
    ];
    core.estimateCalls = 0;
  });

  tearDown(() async {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    await coordinator.dispose();
    await handler.dispose();
    ConverterCoreJson.shared = null;
  });

  test('1000 position ticks rebuild, publish and call FFI at most once', () async {
    for (var tick = 1; tick <= 1000; tick++) {
      player.tick(Duration(milliseconds: tick * 16));
    }
    await settle();

    expect(snapshots.length, lessThanOrEqualTo(2), reason: 'coarse state did not change');
    expect(
      mediaSessionStates.length,
      lessThanOrEqualTo(2),
      reason: 'MediaSession extrapolates the position itself',
    );
    expect(core.estimateCalls, lessThanOrEqualTo(1), reason: 'same chapter inputs');
  });

  test('a seek still reaches the coordinator and the MediaSession', () async {
    player.tick(const Duration(seconds: 3));
    await settle();
    final before = (snapshots.length, mediaSessionStates.length);

    player.skipForward(seconds: 15);
    await settle();

    expect(snapshots.length, greaterThan(before.$1));
    expect(coordinator.snapshot.position, const Duration(seconds: 18));
    expect(mediaSessionStates.length, greaterThan(before.$2));
    expect(handler.playbackState.value.updatePosition, const Duration(seconds: 18));
  });

  test('coarse changes still publish: pause and chapter', () async {
    await player.pause();
    await settle();
    expect(coordinator.snapshot.isPlaying, isFalse);
    expect(handler.playbackState.value.playing, isFalse);

    player.nextChapter();
    await settle();
    expect(coordinator.snapshot.chapterIndex, 1);
    expect(handler.playbackState.value.queueIndex, 1);
  });

  test('the live position is readable between coarse publishes', () async {
    player.tick(const Duration(seconds: 2));
    await settle();
    expect(coordinator.snapshot.position, const Duration(seconds: 2));
  });

  test('the fine tick stream is bounded to 4 Hz', () async {
    final ticks = <Duration>[];
    final sub = coordinator.positionTicks.listen(ticks.add);
    for (var tick = 1; tick <= 1000; tick++) {
      player.tick(Duration(milliseconds: tick * 16));
    }
    await settle();
    await sub.cancel();
    expect(ticks.length, lessThanOrEqualTo(70)); // 16 s at 4 Hz
    expect(ticks.length, greaterThan(40));
  });
}
