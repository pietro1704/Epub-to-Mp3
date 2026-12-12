import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

import 'package:flutter_app/features/playback/audio_player_interface.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/playback_snapshot.dart';

void main() {
  group('BackgroundAudioMetadataMapper', () {
    test('maps book, chapter, cover and duration to MediaItem', () {
      final item = BackgroundAudioMetadataMapper.toMediaItem(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'The Book',
          author: 'Author',
          chapterTitle: 'Chapter 2',
          coverArtUri: 'https://example.test/cover.jpg',
          duration: Duration(minutes: 12),
        ),
      );

      expect(item.id, 'book-1:chapter-2');
      expect(item.title, 'Chapter 2');
      expect(item.album, 'The Book');
      expect(item.artist, 'Author');
      expect(item.artUri, Uri.parse('https://example.test/cover.jpg'));
      expect(item.duration, const Duration(minutes: 12));
    });

    test('uses the book title as artist when metadata has no author', () {
      for (final author in [null, '  ']) {
        final item = BackgroundAudioMetadataMapper.toMediaItem(
          BackgroundAudioMetadata(
            bookId: 'book-1',
            bookTitle: 'The Book',
            chapterTitle: 'Opening Chapter',
            author: author,
          ),
        );
        expect(item.artist, 'The Book');
        expect(item.title, 'Opening Chapter');
        expect(item.album, 'The Book');
      }
    });

    test('uses book title when chapter title is absent', () {
      final item = BackgroundAudioMetadataMapper.toMediaItem(
        const BackgroundAudioMetadata(bookId: 'book-1', bookTitle: 'The Book'),
      );
      expect(item.id, 'book-1:book');
      expect(item.title, 'The Book');
      expect(item.album, 'The Book');
    });
  });

  group('BackgroundAudioHandler', () {
    late FakeAudioPlayerService player;
    late BackgroundAudioHandler handler;

    setUp(() {
      if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
      player = FakeAudioPlayerService();
      handler = BackgroundAudioHandler(player);
    });

    test(
      'every remote jump reports itself so the reader can follow again',
      () async {
        var jumps = 0;
        handler.onRemoteJump = () => jumps++;
        await handler.seek(const Duration(seconds: 5));
        await handler.fastForward();
        await handler.rewind();
        await handler.skipToNext();
        await handler.skipToPrevious();
        expect(jumps, 5);
      },
    );

    tearDown(() async {
      ConverterCoreJson.shared = null;
      await handler.dispose();
    });

    test('maps media commands to the existing AudioPlayerInterface', () async {
      await handler.play();
      expect(player.isPlaying, isTrue);
      await handler.pause();
      expect(player.isPlaying, isFalse);

      await handler.seek(const Duration(seconds: 7));
      expect(player.positionSeconds, 7);
      await handler.setSpeed(1.5);
      expect(player.speed, 1.5);
    });

    test(
      'maps skip and chapter commands without replacing player logic',
      () async {
        await handler.skipToNext();
        await handler.skipToPrevious();
        await handler.fastForward();
        expect(player.positionSeconds, 15);
        await handler.rewind();
        expect(player.positionSeconds, 0);
      },
    );

    test('publishes metadata and playback state from the player', () async {
      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'The Book',
          chapterTitle: 'Chapter 1',
          duration: Duration(seconds: 42),
        ),
      );
      expect(handler.mediaItem.value?.title, 'Chapter 1');
      expect(handler.mediaItem.value?.duration, const Duration(seconds: 42));

      await handler.play();
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
      expect(handler.playbackState.value.speed, 1.0);
    });

    test('the media session has a duration before the chapter is synthesized', () async {
      // Nothing is measured and the chapter is only queued: the notification
      // and lock screen still need a length to show elapsed and remaining time.
      await player.setQueue([
        const ChapterProgress(
          index: 0,
          name: 'One',
          status: 'pending',
          chars: 1500,
        ),
      ]);
      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'The Book',
          chapterTitle: 'One',
        ),
      );
      await handler.play();
      expect(
        handler.mediaItem.value?.duration,
        const Duration(seconds: 100),
        reason: '1500 characters at 15 characters per second',
      );
    });

    group('external next/previous buttons (REMOTE-BUTTON-MODE)', () {
      // Car head units, headphones, the lock screen and the notification all send
      // skipToNext / skipToPrevious.
      test('default: they go to the next / previous chapter', () async {
        expect(handler.remoteButtonMode, RemoteButtonMode.chapter);
        await player.setQueue([
          const ChapterProgress(
            index: 0,
            name: 'One',
            status: 'completed',
            downloadUrl: 'file:///a.mp3',
          ),
          const ChapterProgress(
            index: 1,
            name: 'Two',
            status: 'completed',
            downloadUrl: 'file:///b.mp3',
          ),
        ]);
        final before = player.currentIndexValue;
        await handler.skipToNext();
        expect(player.currentIndexValue, (before ?? 0) + 1);
        await handler.skipToPrevious();
        expect(player.currentIndexValue, before);
        expect(player.positionSeconds, 0, reason: 'no seconds were skipped');
      });

      test(
        'skip mode: next / previous skip the configured forward / back seconds',
        () async {
          player.seekForwardSeconds = 45;
          player.seekBackwardSeconds = 30;
          handler.remoteButtonMode = RemoteButtonMode.seconds;
          await player.seek(const Duration(seconds: 100));
          final chapter = player.currentIndexValue;
          await handler.skipToNext();
          expect(player.positionSeconds, 145);
          await handler.skipToPrevious();
          expect(player.positionSeconds, 115);
          expect(
            player.currentIndexValue,
            chapter,
            reason: 'the chapter did not change',
          );
        },
      );

      test('the published controls follow the mode', () async {
        List<MediaAction> actions() =>
            handler.playbackState.value.systemActions.toList();
        expect(
          handler.playbackState.value.controls.map((c) => c.action),
          containsAll([MediaAction.skipToPrevious, MediaAction.skipToNext]),
        );
        handler.remoteButtonMode = RemoteButtonMode.seconds;
        final controls = handler.playbackState.value.controls
            .map((c) => c.action)
            .toList();
        expect(
          controls,
          containsAll([MediaAction.rewind, MediaAction.fastForward]),
        );
        expect(controls, isNot(contains(MediaAction.skipToNext)));
        expect(controls, isNot(contains(MediaAction.skipToPrevious)));
        expect(
          actions(),
          containsAll([MediaAction.seekForward, MediaAction.seekBackward]),
        );
        // A head unit that only knows track commands still gets the seconds behaviour above.
      });
    });

    group('Android background foreground-service keep-alive', () {
      test(
        'keeps playing=true across buffering, loading and chapter-end gaps so AudioService never drops foreground or wake lock',
        () async {
          final bufferingPlayer = _BufferingFakePlayer();
          final bufferingHandler = BackgroundAudioHandler(bufferingPlayer);
          addTearDown(bufferingHandler.dispose);

          Future<void> emitAndPump(
            PlaybackPhase phase, {
            required bool wantsToPlay,
          }) async {
            bufferingPlayer.emit(phase, wantsToPlay: wantsToPlay);
            await Future<void>.delayed(Duration.zero);
          }

          await emitAndPump(PlaybackPhase.playing, wantsToPlay: true);
          expect(bufferingHandler.playbackState.value.playing, isTrue);
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.ready,
          );

          // Live chunk underrun: ExoPlayer enters buffering while playWhenReady is still true.
          await emitAndPump(PlaybackPhase.buffering, wantsToPlay: true);
          expect(
            bufferingHandler.playbackState.value.playing,
            isTrue,
            reason: 'dropping playing to false triggers stopForeground + releaseWakeLock in AudioService',
          );
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.buffering,
          );

          // Chapter boundary while next chapter is still synthesizing.
          await emitAndPump(PlaybackPhase.completed, wantsToPlay: true);
          expect(bufferingHandler.playbackState.value.playing, isTrue);
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.buffering,
          );

          // Transient idle during a live source reload must not stop AudioService.
          await emitAndPump(PlaybackPhase.idle, wantsToPlay: true);
          expect(bufferingHandler.playbackState.value.playing, isTrue);
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.loading,
          );

          // Genuine pause drops playing=false so the notification can detach and be dismissed.
          await emitAndPump(PlaybackPhase.paused, wantsToPlay: false);
          expect(bufferingHandler.playbackState.value.playing, isFalse);
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.ready,
          );

          // True end of book (no pending chapters) drops playing=false.
          await emitAndPump(PlaybackPhase.completed, wantsToPlay: false);
          expect(bufferingHandler.playbackState.value.playing, isFalse);
          expect(
            bufferingHandler.playbackState.value.processingState,
            AudioProcessingState.completed,
          );
        },
      );

      test(
        'initial playback preparation promotes AudioService to foreground before the first chunk arrives',
        () async {
          final coordinator = PlaybackCoordinator(player);
          addTearDown(coordinator.dispose);

          expect(handler.playbackState.value.playing, isFalse);
          coordinator.beginInitialAudioRequest();
          await Future<void>.delayed(Duration.zero);
          expect(
            handler.playbackState.value.playing,
            isTrue,
            reason: 'foreground service must start while the app is still in front, before locking the screen',
          );
          expect(
            handler.playbackState.value.processingState,
            AudioProcessingState.loading,
          );

          coordinator.finishInitialAudioRequest();
          await Future<void>.delayed(Duration.zero);
          expect(handler.playbackState.value.playing, isFalse);
        },
      );
    });
  });
}

class _BufferingFakePlayer extends FakeAudioPlayerService {
  PlaybackPhase _phase = PlaybackPhase.idle;
  bool _wants = false;

  @override
  PlaybackPhase get phase => _phase;

  @override
  bool get isPlaying => _phase == PlaybackPhase.playing;

  @override
  bool get isLoading =>
      _phase == PlaybackPhase.loading || _phase == PlaybackPhase.buffering;

  @override
  bool get wantsToPlay => _wants;

  void emit(PlaybackPhase nextPhase, {required bool wantsToPlay}) {
    _phase = nextPhase;
    _wants = wantsToPlay;
    // Trigger stateChanges through a position tick.
    tick(Duration(milliseconds: (positionSeconds * 1000).round()));
  }
}
