import 'dart:async';

import 'audio_player_service.dart';
import 'chapter_duration_estimate.dart';
import 'position_jump_detector.dart';
import '../../services/conversion/converter_core_json.dart';

const _unchangedIdentity = Object();

/// Immutable state published by the playback coordinator.
class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.revision,
    required this.isPlaying,
    required this.isLoading,
    required this.position,
    required this.duration,
    required this.playerIndex,
    required this.chapterIndex,
    required this.speed,
    this.phase = PlaybackPhase.idle,
  });

  const PlaybackSnapshot.initial()
    : revision = 0,
      isPlaying = false,
      isLoading = false,
      position = Duration.zero,
      duration = Duration.zero,
      playerIndex = null,
      chapterIndex = null,
      speed = 1.0,
      phase = PlaybackPhase.idle;

  final PlaybackPhase phase;
  final int revision;
  final bool isPlaying;
  final bool isLoading;
  final Duration position;
  final Duration duration;
  final int? playerIndex;
  final int? chapterIndex;
  final double speed;

  PlaybackSnapshot copyWith({
    PlaybackPhase? phase,
    bool? isPlaying,
    bool? isLoading,
    Duration? position,
    Duration? duration,
    Object? playerIndex = _unchangedIdentity,
    Object? chapterIndex = _unchangedIdentity,
    double? speed,
  }) {
    return PlaybackSnapshot(
      phase: phase ?? this.phase,
      revision: revision + 1,
      isPlaying: isPlaying ?? this.isPlaying,
      isLoading: isLoading ?? this.isLoading,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      playerIndex: identical(playerIndex, _unchangedIdentity)
          ? this.playerIndex
          : playerIndex as int?,
      chapterIndex: identical(chapterIndex, _unchangedIdentity)
          ? this.chapterIndex
          : chapterIndex as int?,
      speed: speed ?? this.speed,
    );
  }
}

/// Single source of truth for playback UI and system integrations.
class PlaybackCoordinator {
  PlaybackCoordinator(this.player, {this._core}) {
    _changes = player.stateChanges.listen((_) => _onPlayerChange());
    _durationChanges = player.durationChanges.listen((_) => _publish());
    _publish();
  }

  final AudioPlayerInterface player;
  final ConverterCoreJson? _core;
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<Duration?> _durationChanges;
  final _jumps = PositionJumpDetector();
  Object? _publishedKey;
  final _controller = StreamController<PlaybackSnapshot>.broadcast();
  PlaybackSnapshot _snapshot = const PlaybackSnapshot.initial();
  bool _disposed = false;
  bool _initialAudioPending = false;
  int _bookSelectionGeneration = 0;

  Future<bool> selectBook(String bookId) async {
    final generation = ++_bookSelectionGeneration;
    if (player.currentBookId == bookId) return true;
    if (player.hasQueuedAudio) {
      await player.pause();
      if (_disposed || generation != _bookSelectionGeneration) return false;
      player.clearSegmentState();
      await player.setQueue(const []);
      if (_disposed || generation != _bookSelectionGeneration) return false;
    }
    player.currentBookId = bookId;
    _publish();
    return true;
  }

  /// The published coarse state with the player's live position. Coarse state
  /// (chapter, playing, duration, speed) changes seldom; a position tick alone
  /// never publishes, so it is read here instead.
  PlaybackSnapshot get snapshot {
    final live = _livePosition();
    if (live == _snapshot.position) return _snapshot;
    return PlaybackSnapshot(
      revision: _snapshot.revision,
      isPlaying: _snapshot.isPlaying,
      phase: _snapshot.phase,
      isLoading: _snapshot.isLoading,
      position: live,
      duration: _snapshot.duration,
      playerIndex: _snapshot.playerIndex,
      chapterIndex: _snapshot.chapterIndex,
      speed: _snapshot.speed,
    );
  }

  /// Coarse state: emits on a change of phase, chapter, duration or speed, and
  /// on a seek. Never on a plain position tick.
  Stream<PlaybackSnapshot> get stream => _controller.stream;

  /// The fine position for a progress widget: at most 4 Hz of media time, and
  /// every seek.
  Stream<Duration> get positionTicks => player.position
      .map((p) => Duration(milliseconds: p.inMilliseconds - p.inMilliseconds % 250))
      .distinct();

  Duration _livePosition() =>
      Duration(milliseconds: (player.positionSeconds * 1000).round());

  void _onPlayerChange() {
    final jumped = _jumps.observe(_livePosition());
    _publish(force: jumped);
  }

  void beginInitialAudioRequest() {
    if (player.isPlaying || player.hasQueuedAudio || _initialAudioPending) {
      return;
    }
    _initialAudioPending = true;
    player.setPreparingPlayback(true);
    _publish();
  }

  void firstAudioReady() {
    if (!_initialAudioPending) return;
    _initialAudioPending = false;
    player.setPreparingPlayback(false);
    _publish();
  }

  void finishInitialAudioRequest() {
    if (!_initialAudioPending) return;
    _initialAudioPending = false;
    player.setPreparingPlayback(false);
    _publish();
  }

  void _publish({bool force = false}) {
    if (_disposed) return;
    final playerIndex = player.currentIndexValue;
    final chapterIndex = playerIndex == null
        ? null
        : player.chapterIndexForPlayerIndex(playerIndex);
    final chapter =
        chapterIndex != null &&
            chapterIndex >= 0 &&
            chapterIndex < player.chapters.length
        ? player.chapters[chapterIndex]
        : null;
    final seconds = effectiveChapterDurationSeconds(
      player,
      chapter,
      core: _core,
    );
    final phase = _initialAudioPending ? PlaybackPhase.loading : player.phase;
    final isLoading = _initialAudioPending || player.isLoading;
    final duration = Duration(milliseconds: (seconds * 1000).round());
    final key = (
      player.isPlaying,
      phase,
      isLoading,
      duration,
      playerIndex,
      chapterIndex,
      player.speed,
      // What the mini player shows besides the transport: the book that owns the
      // queue and the chapter in it.
      player.currentBookId,
      player.hasQueuedAudio,
      chapter?.index,
      chapter?.displayTitle,
    );
    if (!force && key == _publishedKey) return;
    _publishedKey = key;
    final next = PlaybackSnapshot(
      revision: _snapshot.revision + 1,
      isPlaying: player.isPlaying,
      phase: phase,
      isLoading: isLoading,
      position: _livePosition(),
      duration: duration,
      playerIndex: playerIndex,
      chapterIndex: chapterIndex,
      speed: player.speed,
    );
    _snapshot = next;
    _jumps.markPublished(next.position);
    _controller.add(next);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_initialAudioPending) {
      _initialAudioPending = false;
      player.setPreparingPlayback(false);
    }
    await _changes.cancel();
    await _durationChanges.cancel();
    await _controller.close();
  }
}
