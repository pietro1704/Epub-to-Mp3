import 'dart:async';
import 'dart:typed_data';

import '../../models/job_snapshot.dart';
import 'growing_chapter_audio_source.dart';

abstract interface class StreamingChapterPlayer {
  void registerGrowingChapter(
    int chapterIndex,
    GrowingChapterAudioSource source,
  );
  void finishGrowingChapter(int chapterIndex, String finalPath);

  /// Asked to convert a dead live chapter again, from a position in seconds.
  set onLiveChapterFailed(
    Future<void> Function(int chapterIndex, double positionSeconds)? restart,
  );
}

enum PlaybackPhase {
  idle,
  loading,
  buffering,
  playing,
  paused,
  completed,
  failed,
}

abstract class AudioPlayerInterface {
  /// Identity of the exact audible media item, not a chapter-wide guess.
  Uri? get currentAudioUri => null;

  /// The text position that the anchors of the audible streamed chunks give for
  /// [mediaPosition]; null when the playing audio carries none.
  int? estimatedSourceOffsetAt(Duration mediaPosition) => null;
  String? currentBookId;
  int seekForwardSeconds = 15;
  int seekBackwardSeconds = 15;

  /// How far to step back from [positionSeconds] (in the current chapter) when
  /// paused playback resumes; set by the app from converter-core's rule.
  double Function(double positionSeconds)? resumeRewindSeconds;
  List<int> sourceChapterIndices = const [];

  /// Adds the requested source chapter to the playback queue when available.
  ///
  /// [seekable] is true when the caller will seek inside the chapter (it needs the finished
  /// audio) and false for plain next/previous (listening may start while it is synthesized).
  Future<bool> Function(int sourceChapter, {required bool seekable})?
  onPrepareSourceChapter;

  /// A skip landed outside the audio that exists (the playing chapter is still
  /// being synthesized, so it cannot be sought). The owner restarts synthesis at
  /// the estimated text position of [target] (media time in that chapter's audio)
  /// and returns true; false lets the skip continue into the next chapter.
  Future<bool> Function(int sourceChapter, Duration target)? onSkipOutsideCache;
  PlaybackPhase get phase => isLoading
      ? PlaybackPhase.loading
      : isPlaying
      ? PlaybackPhase.playing
      : hasQueuedAudio
      ? PlaybackPhase.paused
      : PlaybackPhase.idle;
  Stream<PlaybackPhase> get phases => playing.map((_) => phase);

  /// Emits whenever an observable playback value changes: phase, position or
  /// queue index. Playback observers subscribe here instead of wiring those
  /// source streams themselves, so the change definition has one owner.
  Stream<void> get stateChanges {
    final subscriptions = <StreamSubscription<dynamic>>[];
    late final StreamController<void> controller;
    controller = StreamController<void>(
      sync: true,
      onListen: () {
        final sources = <Stream<dynamic>>[phases, position, currentIndex];
        for (final source in sources) {
          subscriptions.add(
            source.listen(
              (_) => controller.add(null),
              onError: controller.addError,
            ),
          );
        }
      },
      onCancel: () async {
        final active = List.of(subscriptions);
        subscriptions.clear();
        for (final subscription in active) {
          await subscription.cancel();
        }
      },
    );
    return controller.stream;
  }

  Stream<Duration> get position;
  Stream<bool> get playing;
  bool get isPlaying;
  bool get isLoading;

  /// True while an active playback session wants audio playing (playing,
  /// preparing initial synthesis, buffering, or waiting for the next streaming
  /// chapter). Android's MediaSession keeps its foreground service and wake
  /// lock alive while this is true, and detaches only on an actual pause/stop.
  bool get wantsToPlay => isPlaying;

  /// Marks initial synthesis before the first audio chunk is queued so Android
  /// can promote the media service to foreground while the app is still visible.
  void setPreparingPlayback(bool preparing) {}

  /// The listener paused since the current preparation began.
  bool get preparationCancelled => false;
  Stream<int?> get currentIndex;
  int? get currentIndexValue;
  String? get activeSentenceId;
  Stream<String?> get activeSentenceStream;
  double get speed;
  double get sleepTimerRemaining;
  Stream<double> get sleepTimerStream;
  double get positionSeconds;
  double get durationSeconds;

  /// Duration can arrive while playback is stationary and position emits nothing.
  Stream<Duration?> get durationChanges => const Stream.empty();
  Uint8List? get coverArtData;
  set coverArtData(Uint8List? value);
  List<ChapterProgress> get chapters;
  bool get hasQueuedAudio;
  int chapterIndexForPlayerIndex(int playerIndex);

  Future<void> setQueue(List<ChapterProgress> chapters);
  void enqueueSegment(Uri uri, {String? sentenceId, int chapterIndex});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position, {int? index});
  Future<void> setSpeed(double speed);
  void skipForward({int? seconds});
  void skipBackward({int? seconds});
  void nextChapter();
  void previousChapter();
  void togglePlayPause();
  void setSleepTimer({required double seconds});
  void clearSegmentState();
  Future<void> dispose();
}
