import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:just_audio/just_audio.dart';

import '../../models/job_snapshot.dart';
import '../../services/latency_observation.dart';
import 'file_narration_timelines.dart';
import 'growing_chapter_audio_source.dart';
import 'playback_sleep_timer.dart';
import '../../services/device_log.dart';
import 'produced_chapter_audio.dart';

import 'audio_player_interface.dart';
import 'audio_playback_state.dart';

export 'audio_player_interface.dart';

part 'audio_player_navigation.dart';

class _GrowingChapterEntry {
  _GrowingChapterEntry(this.source);
  final GrowingChapterAudioSource source;
  String? finalPath;
  Uri get identity => Uri(scheme: 'growing', path: source.requestId);
  bool matches(Uri uri) =>
      uri == identity || finalPath != null && uri == Uri.file(finalPath!);
}

class AudioPlayerService extends AudioPlayerInterface
    with _AudioPlayerNavigation
    implements StreamingChapterPlayer {
  AudioPlayerService({AudioPlayer? player})
    : _player = player ?? AudioPlayer() {
    _playbackState = AudioPlaybackState(_player);
  }

  @override
  final AudioPlayer _player;
  late final AudioPlaybackState _playbackState;
  @override
  PlaybackPhase get phase => _playbackState.phase;
  @override
  Stream<PlaybackPhase> get phases => _playbackState.changes;
  List<ChapterProgress> _chapters = const [];

  @override
  Stream<Duration> get position => _player.positionStream;
  @override
  Stream<Duration?> get durationChanges => _player.durationStream;
  @override
  Stream<bool> get playing =>
      phases.map((phase) => phase == PlaybackPhase.playing);
  @override
  bool get isPlaying => phase == PlaybackPhase.playing;
  @override
  bool get isLoading =>
      _preparingPlayback ||
      phase == PlaybackPhase.loading ||
      phase == PlaybackPhase.buffering;

  bool _preparingPlayback = false;
  bool _preparationCancelled = false;

  @override
  bool get preparationCancelled => _preparationCancelled;

  @override
  void setPreparingPlayback(bool preparing) {
    if (preparing) _preparationCancelled = false;
    if (_preparingPlayback == preparing) return;
    _preparingPlayback = preparing;
    _playbackState.notify();
  }

  bool get _hasPendingChapterAudio {
    if (_growingChapters.values.any((entry) => !entry.source.isComplete)) {
      return true;
    }
    final index = _player.currentIndex;
    if (index == null || index < 0 || index >= _playableMap.length) {
      return false;
    }
    return _playableMap[index] + 1 < _chapters.length;
  }

  @override
  bool get wantsToPlay {
    if (_preparingPlayback) return true;
    if (!_player.playing) return false;
    return switch (phase) {
      PlaybackPhase.playing ||
      PlaybackPhase.loading ||
      PlaybackPhase.buffering => true,
      PlaybackPhase.completed => _hasPendingChapterAudio,
      PlaybackPhase.idle ||
      PlaybackPhase.paused ||
      PlaybackPhase.failed => false,
    };
  }

  @override
  Stream<int?> get currentIndex => _player.currentIndexStream.asyncMap(
    // While items are inserted, the platform index and the chapter map disagree.
    (index) => _queueInsertion?.then((_) => _player.currentIndex) ?? index,
  );

  Future<void>? _queueInsertion;
  @override
  int? get currentIndexValue => _player.currentIndex;
  AudioPlayer get raw => _player;
  @override
  Uri? get currentAudioUri {
    final source = _player.sequenceState.currentSource;
    if (source is UriAudioSource) return source.uri;
    final index = currentIndexValue;
    if (index == null) return null;
    final queueIndex = chapterIndexForPlayerIndex(index);
    if (queueIndex < 0 || queueIndex >= chapters.length) return null;
    final path = _growingChapters[chapters[queueIndex].index]?.finalPath;
    return path == null ? null : Uri.file(path);
  }

  @override
  int? estimatedSourceOffsetAt(Duration mediaPosition) {
    final source = _player.sequenceState.currentSource;
    final live = source is LiveChapterAudioSource
        ? source.live
        : _producedCopies.liveOf(source);
    if (live != null) return live.sourceOffsetAt(mediaPosition);
    // A finished chapter file says itself which text each stretch of its audio speaks.
    return source is UriAudioSource
        ? _fileTimelines.sourceOffsetAt(
            source,
            source.uri,
            mediaPosition,
            _player.duration,
          )
        : null;
  }

  final _fileTimelines = FileNarrationTimelines();

  bool _isSegmentMode = false;
  int _segmentChapterIndex = -1;
  final List<String> _segmentSentenceIds = [];
  String? _activeSentenceId;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<PlayerState>? _playabilitySub;
  StreamSubscription<Duration>? _audibilitySub;
  String? _playbackJourneyId;
  String? _seekJourneyId;

  @override
  String? get activeSentenceId => _activeSentenceId;

  final _sentenceController = StreamController<String?>.broadcast();
  @override
  Stream<String?> get activeSentenceStream => _sentenceController.stream;

  @override
  Uint8List? coverArtData;

  late final PlaybackSleepTimer _sleepTimer = PlaybackSleepTimer(
    () => _player.pause(),
  );
  @override
  double get sleepTimerRemaining => _sleepTimer.remaining;

  @override
  Stream<double> get sleepTimerStream => _sleepTimer.stream;

  double _speed = 1.0;
  @override
  double get speed => _speed;

  /// Maps player index → _chapters index (skipped chapters have no audio).
  List<int> _playableMap = const [];

  Future<void> _segmentUpdates = Future<void>.value();
  int _segmentGeneration = 0;
  List<Uri> _chapterQueueURLs = const [];
  Future<void> _chapterQueueUpdates = Future.value();
  @override
  int _seekGeneration = 0;
  final Map<int, _GrowingChapterEntry> _growingChapters = {};

  @override
  void registerGrowingChapter(
    int chapterIndex,
    GrowingChapterAudioSource source,
  ) {
    final old = _growingChapters[chapterIndex];
    if (old != null && !old.source.isComplete) {
      old.source.fail(StateError('Chapter stream replaced'));
    }
    _growingChapters[chapterIndex] = _GrowingChapterEntry(source);
    source.onReload = () => unawaited(
      _producedCopies.keepPositionOnReload(source).catchError((Object error) {
        debugPrint('AudioPlayer: stream reload recovery failed: $error');
      }),
    );
    unawaited(
      source.finished.then((_) {
        if (source.hasFailed) {
          _stopIfPlayingFailedLiveSource(chapterIndex, source);
        }
      }),
    );
  }

  void _stopIfPlayingFailedLiveSource(
    int chapterIndex,
    GrowingChapterAudioSource source,
  ) {
    if (!identical(_growingChapters[chapterIndex]?.source, source)) return;
    final current = _player.sequenceState.currentSource;
    if (current is! LiveChapterAudioSource ||
        !identical(current.live, source)) {
      return;
    }
    if (!_player.playing && _player.processingState == ProcessingState.idle) {
      return;
    }
    unawaited(
      _updateChapterQueue(() async {
        if (!identical(_growingChapters[chapterIndex]?.source, source)) return;
        final active = _player.sequenceState.currentSource;
        if (active is! LiveChapterAudioSource ||
            !identical(active.live, source)) {
          return;
        }
        await _player.stop();
        _playbackState.beginRequest(_player.playerState);
      }),
    );
  }

  @override
  void finishGrowingChapter(int chapterIndex, String finalPath) {
    _growingChapters[chapterIndex]?.finalPath = finalPath;
  }

  @override
  Future<void> setQueue(List<ChapterProgress> chapters) =>
      _updateChapterQueue(() => _setChapterQueue(chapters));

  Future<void> _updateChapterQueue(Future<void> Function() update) {
    final pending = _chapterQueueUpdates.then((_) => update());
    _chapterQueueUpdates = pending.catchError((Object _) {});
    return pending;
  }

  Future<void> _setChapterQueue(List<ChapterProgress> chapters) async {
    if (chapters.isEmpty) {
      // An empty queue is how callers clear the player (switching books,
      // removing derived data); it is not a failed request.
      await _clearChapterQueue();
      return;
    }
    _playbackState.beginRequest(_player.playerState);
    debugPrint('AudioPlayer setQueue chapters=${chapters.length}');
    final children = <AudioSource>[];
    final map = <int>[];
    final urls = <Uri>[];
    for (var i = 0; i < chapters.length; i++) {
      final c = chapters[i];
      if (c.downloadUrl != null) {
        final growing = _growingChapters[c.index];
        final identity = Uri.parse(c.downloadUrl!);
        if (growing != null && growing.matches(identity)) {
          children.add(await growing.source.playerSource());
          urls.add(growing.identity);
          map.add(i);
          continue;
        }
        final url = _resolveLocal(c.downloadUrl!);
        if (url == null) continue;
        if (growing != null && growing.matches(url)) {
          children.add(await growing.source.playerSource());
          urls.add(growing.identity);
        } else {
          children.add(AudioSource.uri(url));
          urls.add(url);
        }
        map.add(i);
      }
    }
    // Items already queued stay where the platform player has them, so the current one is
    // never reloaded. A player that loaded nothing yet is rebuilt: it has nothing to keep.
    final previousURLs = _chapterQueueURLs;
    var kept = 0;
    var appendedOnly = true;
    for (var i = 0; i < urls.length && kept < previousURLs.length; i++) {
      if (urls[i] == previousURLs[kept]) {
        kept++;
      } else {
        appendedOnly = false;
      }
    }
    final keepsExistingQueue =
        !_isSegmentMode &&
        previousURLs.isNotEmpty &&
        kept == previousURLs.length &&
        (appendedOnly || _player.processingState != ProcessingState.idle);
    final playerIndex = _player.currentIndex;
    final playing = _sourceAt(playerIndex);
    final playingURL = playerIndex != null && playerIndex < previousURLs.length
        ? previousURLs[playerIndex]
        : null;
    debugPrint('AudioPlayer resolvedSources=${urls.length} urls=$urls');
    if (children.isEmpty) {
      _chapters = chapters;
      _playableMap = map;
      _playbackState.fail();
      throw StateError('No playable audio sources were produced by Rust');
    }

    if (keepsExistingQueue) {
      // The player reached the end of the last queued chapter while the next
      // one was still being synthesized: appended audio is not resumed by the
      // platform player, so continue with the first new chapter.
      final ended =
          _player.playing &&
          _player.processingState == ProcessingState.completed;
      final inserted = Completer<void>();
      _queueInsertion = inserted.future;
      try {
        _chapters = chapters;
        _playableMap = map;
        var old = 0;
        for (var index = 0; index < children.length; index++) {
          if (old < previousURLs.length && urls[index] == previousURLs[old]) {
            old++;
          } else {
            await (appendedOnly
                ? _player.addAudioSource(children[index])
                : _player.insertAudioSource(index, children[index]));
          }
        }
        _chapterQueueURLs = urls;
      } finally {
        _queueInsertion = null;
        inserted.complete();
      }
      final next = playingURL == null
          ? previousURLs.length
          : urls.indexOf(playingURL) + 1;
      if (ended && next < children.length) {
        // Android answers a seek only once the target is ready, and a chapter still being
        // synthesized gets ready only after this queue update returns: do not wait.
        unawaited(
          _player.seek(Duration.zero, index: next).catchError((Object error) {
            debugPrint(
              'AudioPlayer: could not continue to the next chapter: $error',
            );
          }),
        );
        unawaited(_player.play());
      }
      return;
    }

    _chapters = chapters;
    _playableMap = map;
    // A rebuilt queue starts at its first item unless told where the chapter went.
    final keptIndex = _isSegmentMode || playing == null
        ? -1
        : map.indexWhere((i) => chapters[i].index == playing);
    final position = keptIndex >= 0 && urls[keptIndex] == playingURL
        ? _player.position
        : Duration.zero;
    _isSegmentMode = false;
    _segmentGeneration++;
    await _segmentUpdates;
    _chapterQueueURLs = urls;
    try {
      await _player.setAudioSources(
        children,
        preload: false,
        initialIndex: keptIndex < 0 ? null : keptIndex,
        initialPosition: keptIndex < 0 ? null : position,
      );
      await _restoreSpeed();
    } catch (_) {
      _playbackState.fail();
      rethrow;
    }
    _recordQueuedAudio();
  }

  Future<void> _clearChapterQueue() async {
    _preparingPlayback = false;
    _dropPendingSkip();
    _isSegmentMode = false;
    _segmentGeneration++;
    _chapters = const [];
    _playableMap = const [];
    _chapterQueueURLs = const [];
    _growingChapters.clear();
    _producedCopies.clear();
    await _segmentUpdates;
    await _player.stop();
    await _player.clearAudioSources();
    _playbackState.beginRequest(_player.playerState);
  }

  @visibleForTesting
  @override
  bool get hasQueuedAudio => _chapterQueueURLs.isNotEmpty || _isSegmentMode;

  @override
  void enqueueSegment(Uri uri, {String? sentenceId, int chapterIndex = 0}) {
    final replacesChapter = chapterIndex != _segmentChapterIndex;
    if (replacesChapter) {
      _segmentGeneration++;
      _segmentChapterIndex = chapterIndex;
      _segmentSentenceIds.clear();

      _chapterQueueURLs = const [];
    }
    if (sentenceId != null) {
      _segmentSentenceIds.add(sentenceId);
      if (_segmentSentenceIds.length == 1) {
        _activeSentenceId = sentenceId;
        _sentenceController.add(sentenceId);
      }
    }

    final generation = _segmentGeneration;
    _segmentUpdates = _segmentUpdates
        .then((_) async {
          if (generation != _segmentGeneration) return;
          if (replacesChapter) {
            await _player.setAudioSources([
              AudioSource.uri(uri),
            ], preload: false);
          } else {
            await _player.addAudioSource(AudioSource.uri(uri));
          }
        })
        .catchError((Object error) {
          if (generation == _segmentGeneration) _playbackState.fail();
        });
    _recordQueuedAudio();

    if (!_isSegmentMode) {
      _isSegmentMode = true;
      _listenSegmentTransitions();
    }
  }

  void _listenSegmentTransitions() {
    _indexSub?.cancel();
    _indexSub = _player.currentIndexStream.listen((idx) {
      if (idx != null && _isSegmentMode && idx < _segmentSentenceIds.length) {
        _activeSentenceId = _segmentSentenceIds[idx];
        _sentenceController.add(_activeSentenceId);
      }
    });
  }

  /// Chapter audio is local: `file:` URIs or absolute paths. Relative paths
  /// and plain `http` URLs were only playable through the removed remote
  /// backend base URL, so they are skipped exactly as when no base was set.
  Uri? _resolveLocal(String urlOrPath) {
    if (urlOrPath.startsWith('/')) return Uri.file(urlOrPath);
    if (!urlOrPath.startsWith('http') && !urlOrPath.startsWith('file:')) {
      return null;
    }
    final url = Uri.parse(urlOrPath);
    return url.scheme == 'http' ? null : url;
  }

  /// Asked to convert a live chapter again, from the given position in seconds,
  /// because the synthesis that fed its source died.
  Future<void> Function(int chapterIndex, double positionSeconds)?
  _onLiveChapterFailed;

  @override
  set onLiveChapterFailed(
    Future<void> Function(int chapterIndex, double positionSeconds)? restart,
  ) => _onLiveChapterFailed = restart;

  /// A dead live source answers every request with a failure and the platform
  /// player stays in error. It is dropped and a new conversion is requested.
  Future<bool> _restartFailedLiveChapter() async {
    final restart = _onLiveChapterFailed;
    final playerIndex = _player.currentIndex ?? 0;
    if (restart == null ||
        playerIndex < 0 ||
        playerIndex >= _playableMap.length ||
        _playableMap[playerIndex] >= _chapters.length) {
      return false;
    }
    final chapterIndex = _chapters[_playableMap[playerIndex]].index;
    final entry = _growingChapters[chapterIndex];
    if (entry == null || !entry.source.hasFailed) return false;
    _growingChapters.remove(chapterIndex);
    await restart(chapterIndex, positionSeconds);
    return true;
  }

  @override
  Future<void> play() async {
    DeviceLog.log('playback', 'play_requested');
    _preparationCancelled = false;
    await _segmentUpdates;
    debugPrint(
      'AudioPlayer play requested sourceCount=${_chapterQueueURLs.length} segment=$_isSegmentMode',
    );
    if (!hasQueuedAudio) {
      debugPrint('AudioPlayer play ignored: no queued audio');
      return;
    }
    if (await _restartFailedLiveChapter()) return;
    final restart = phase == PlaybackPhase.completed;
    if (!restart && phase != PlaybackPhase.failed) await _rewindAfterPause();
    if (restart || phase == PlaybackPhase.failed) {
      if (restart) {
        // Reopen the decoder: some desktop backends retain completed after seek.
        await _player.stop();
        await _player.seek(Duration.zero);
      } else {
        await _player.pause();
      }
    }
    _playbackJourneyId ??= latencyObservations.begin(
      LatencyJourneyKind.progressivePlayback,
      LatencyTransition.playRequested,
    );
    _recordQueuedAudio();
    _listenForPlayableAudio();
    _listenForAudibleOutput();
    _playbackState.beginRequest(_player.playerState);
    try {
      await _player.play();
    } catch (_) {
      _playbackState.fail();
      rethrow;
    }
  }

  /// Steps back before paused playback resumes (RESUME-REWIND-AFTER-PAUSE). Segment
  /// mode is left alone: its position is inside one sentence, not the chapter.
  Future<void> _rewindAfterPause() async {
    final rewind = resumeRewindSeconds;
    if (rewind == null || _isSegmentMode || isPlaying) return;
    final position = positionSeconds;
    final seconds = rewind(position);
    if (!(seconds > 0)) return;
    final target = (position - seconds).clamp(0.0, position);
    debugPrint('AudioPlayer resume rewind ${seconds}s from ${position}s');
    await seek(Duration(milliseconds: (target * 1000).round()));
  }

  @override
  Future<void> pause() {
    DeviceLog.log('playback', 'pause_requested');
    if (_preparingPlayback) {
      _preparationCancelled = true;
      _preparingPlayback = false;
      _playbackState.notify();
    }
    final id = _playbackJourneyId;
    if (id != null) latencyObservations.cancel(id);
    _playbackJourneyId = null;
    return _player.pause();
  }

  @override
  Future<void> seek(Duration position, {int? index}) async {
    final generation = ++_seekGeneration;
    final targetIndex = index ?? _player.currentIndex;
    if (position > Duration.zero && targetIndex != null) {
      final rewind =
          targetIndex == _player.currentIndex && position < _player.position;
      if (!rewind || !await _useProducedAudio(targetIndex)) {
        await _waitForChapterSeek(targetIndex);
      }
    }
    if (generation != _seekGeneration) return;
    final previous = _seekJourneyId;
    if (previous != null) latencyObservations.cancel(previous);
    _seekJourneyId = latencyObservations.begin(
      LatencyJourneyKind.seek,
      LatencyTransition.seekRequested,
    );
    if (index != null &&
        index >= 0 &&
        index < _chapterQueueURLs.length &&
        _player.currentIndex != index) {
      await _selectQueuedChapter(index);
      if (position == Duration.zero || generation != _seekGeneration) return;
      if (_player.processingState != ProcessingState.idle) {
        await _readyChapterEvent(index);
      }
    }
    if (generation != _seekGeneration) return;
    await _player.seek(position);
    await _keepSeekForFirstLoad(position);
  }

  /// just_audio forgets a seek made before the platform player loaded the queue and starts at
  /// its first item, so the place is handed to the load itself.
  @override
  Future<void> _keepSeekForFirstLoad(Duration position) async {
    if (_isSegmentMode ||
        _player.playing ||
        _player.processingState != ProcessingState.idle) {
      return;
    }
    final generation = _seekGeneration;
    await _updateChapterQueue(() async {
      if (generation != _seekGeneration || _player.audioSources.isEmpty) return;
      await _player.setAudioSources(
        List.of(_player.audioSources),
        preload: false,
        initialIndex: _player.currentIndex,
        initialPosition: position,
      );
      await _restoreSpeed();
    });
  }

  @override
  bool _isChapterStillGrowing(int sourceChapter) {
    final entry = _growingChapters[sourceChapter];
    return entry != null && !entry.source.isComplete;
  }

  @override
  bool _isQueuedStreamDead(int playerIndex) {
    if (playerIndex < 0 || playerIndex >= _player.sequence.length) return false;
    final source = _player.sequence[playerIndex];
    return source is LiveChapterAudioSource && source.live.hasFailed;
  }

  /// Seekable stand-ins for growing chapters, each with the live source it was copied from.
  late final ProducedChapterAudio _producedCopies = ProducedChapterAudio(
    _player,
    _updateChapterQueue,
  );

  /// Whether [playerIndex] already holds a seekable copy that reaches [target].
  @override
  bool _isInsideProducedAudio(int playerIndex, Duration target) =>
      _producedCopies.isInside(playerIndex, target);

  /// A live stream cannot be sought: a rewind plays the audio produced so far from a seekable
  /// copy instead. False when [playerIndex] is not a chapter that is still growing.
  @override
  Future<bool> _useProducedAudio(int playerIndex) =>
      _producedCopies.use(playerIndex);

  @override
  Future<void> _waitForChapterSeek(int playerIndex) async {
    if (playerIndex < 0 || playerIndex >= _player.sequence.length) return;
    final source = _player.sequence[playerIndex];
    if (source is! LiveChapterAudioSource) return;

    final generation = _seekGeneration;
    await source.live.waitForSeek();
    final path = source.live.completedPath;
    if (path == null) return;

    // A desktop decoder that opened the live response may keep its original
    // duration and seekability. Load the finished file for subsequent seeks.
    await _updateChapterQueue(() async {
      if (generation != _seekGeneration) return;
      final sources = List<AudioSource>.of(_player.audioSources);
      final index = sources.indexOf(source);
      if (index < 0) return;
      sources[index] = AudioSource.uri(Uri.file(path));
      await _player.setAudioSources(
        sources,
        initialIndex: _player.currentIndex,
        initialPosition: _player.position,
      );
    });
  }

  void _recordQueuedAudio() {
    final id = _playbackJourneyId;
    if (id != null) {
      latencyObservations.record(id, LatencyTransition.audioQueued);
    }
  }

  /// `ready` means the platform player can begin rendering the queued media.
  /// It deliberately precedes the first positive position tick, which is the
  /// earliest truthful boundary available to this client for audible output.
  void _listenForPlayableAudio() {
    _playabilitySub ??= _player.playerStateStream.listen((state) {
      DeviceLog.log('playback', 'state', {
        'playing': state.playing,
        'processing': state.processingState.name,
      });
      if (!isPlayableProcessingState(state.processingState)) return;
      final id = _playbackJourneyId;
      if (id != null) {
        latencyObservations.record(id, LatencyTransition.audioPlayable);
      }
    });
  }

  @visibleForTesting
  static bool isPlayableProcessingState(ProcessingState state) =>
      state == ProcessingState.ready;

  void _listenForAudibleOutput() {
    _audibilitySub ??= _player.positionStream.listen((position) {
      if (position <= Duration.zero) return;
      final playbackId = _playbackJourneyId;
      if (playbackId != null) {
        latencyObservations.record(playbackId, LatencyTransition.audioAudible);
        latencyObservations.finish(playbackId);
        _playbackJourneyId = null;
      }
      final seekId = _seekJourneyId;
      if (seekId != null) {
        latencyObservations.record(seekId, LatencyTransition.seekTargetReached);
        latencyObservations.finish(seekId);
        _seekJourneyId = null;
      }
    });
  }

  /// A platform session starts at 1.0 after a source load; the chosen speed must outlive it.
  Future<void> _restoreSpeed() async {
    if (_player.speed != _speed) await _player.setSpeed(_speed);
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await _player.setSpeed(speed);
  }

  @override
  void togglePlayPause() {
    if (isPlaying || isLoading) {
      unawaited(pause());
    } else {
      unawaited(play());
    }
  }

  @override
  void setSleepTimer({required double seconds}) => _sleepTimer.set(seconds);

  @override
  double get positionSeconds => _player.position.inMilliseconds / 1000.0;

  @override
  double get durationSeconds =>
      (_player.duration?.inMilliseconds ?? 0) / 1000.0;

  @override
  void clearSegmentState() {
    _isSegmentMode = false;
    _segmentChapterIndex = -1;
    _segmentSentenceIds.clear();
    _segmentGeneration++;
    _activeSentenceId = null;
    _sentenceController.add(null);
  }

  @override
  Future<void> dispose() async {
    _dropPendingSkip();
    _seekGeneration++;
    _segmentGeneration++;
    await _segmentUpdates;
    await _chapterQueueUpdates;
    for (final entry in _growingChapters.values) {
      entry.source.fail(StateError('Audio player disposed'));
    }
    _producedCopies.dispose();
    _growingChapters.clear();
    _sleepTimer.cancel();
    _indexSub?.cancel();
    await _playabilitySub?.cancel();
    await _audibilitySub?.cancel();
    await _sentenceController.close();
    await _sleepTimer.close();
    await _playbackState.dispose();
    await _player.dispose();
  }

  @override
  List<ChapterProgress> get chapters => _chapters;

  @override
  int chapterIndexForPlayerIndex(int playerIndex) {
    if (playerIndex < 0 || playerIndex >= _playableMap.length) {
      return playerIndex;
    }
    return _playableMap[playerIndex];
  }
}
