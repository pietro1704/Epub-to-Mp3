import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../../models/app_settings.dart' show RemoteButtonMode;
import 'audio_player_service.dart';
import '../conversion/converter_core_json.dart';
import 'chapter_duration_estimate.dart';
import 'now_playing_leaf.dart';
import 'position_jump_detector.dart';
import 'widget_playback_snapshot.dart';

/// Metadata shared by the Flutter player and Android MediaSession.
class BackgroundAudioMetadata {
  const BackgroundAudioMetadata({
    required this.bookId,
    required this.bookTitle,
    this.author,
    this.chapterTitle,
    this.chapterIndex,
    this.coverArtUri,
    this.duration,
  });

  final String bookId;
  final String bookTitle;
  final String? author;
  final String? chapterTitle;
  final int? chapterIndex;
  final String? coverArtUri;
  final Duration? duration;
}

/// Pure mapping code kept separate so it can be tested on the host platform.
class BackgroundAudioMetadataMapper {
  static MediaItem toMediaItem(BackgroundAudioMetadata metadata) {
    final author = metadata.author;
    final chapterLabel = metadata.chapterTitle?.trim();
    final hasChapter = chapterLabel != null && chapterLabel.isNotEmpty;
    final chapterKey = metadata.chapterIndex != null
        ? 'chapter-${metadata.chapterIndex}'
        : hasChapter
        ? chapterLabel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        : 'book';
    return MediaItem(
      id: '${metadata.bookId}:$chapterKey',
      title: hasChapter ? chapterLabel : metadata.bookTitle,
      album: metadata.bookTitle,
      artist: author == null || author.trim().isEmpty
          ? metadata.bookTitle
          : author,
      artUri: _parseUri(metadata.coverArtUri),
      duration: metadata.duration,
      extras: <String, dynamic>{
        'bookId': metadata.bookId,
        if (metadata.chapterIndex != null)
          'chapterIndex': metadata.chapterIndex,
      },
    );
  }

  static Uri? _parseUri(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return Uri.tryParse(value);
  }
}

/// AudioService adapter over the existing player abstraction.
///
/// It deliberately delegates transport and queue behaviour to
/// [AudioPlayerInterface], preserving the desktop/iOS implementation and its
/// fake test double.
class BackgroundAudioHandler extends BaseAudioHandler {
  BackgroundAudioHandler(
    this.player, {
    this._snapshotStore,
    this._core,
    this.leafResolver,
  }) {
    _changes = player.stateChanges.listen((_) => _onPlayerChange());
    _publishState();
  }

  final ConverterCoreJson? _core;

  /// Resolves the contents entry being narrated; without it the chapter itself is shown.
  final NowPlayingLeafResolver? leafResolver;
  final _jumps = PositionJumpDetector();
  Object? _publishedKey;

  /// A position tick alone does not change what the MediaSession shows: the
  /// system extrapolates the position from `updatePosition` and `speed`.
  /// Publish on a state change, a seek, or a long drift only.
  void _onPlayerChange() {
    final jumped = _jumps.observe(
      Duration(milliseconds: (player.positionSeconds * 1000).round()),
    );
    _publishState(onlyIfChanged: !jumped);
  }

  final AudioPlayerInterface player;
  final WidgetPlaybackSnapshotStore? _snapshotStore;
  late final StreamSubscription<void> _changes;
  bool _disposed = false;
  BackgroundAudioMetadata? _metadata;

  RemoteButtonMode _remoteButtonMode = RemoteButtonMode.chapter;

  /// What the external next/previous buttons do; the published controls follow it.
  RemoteButtonMode get remoteButtonMode => _remoteButtonMode;
  set remoteButtonMode(RemoteButtonMode mode) {
    if (_remoteButtonMode == mode) return;
    _remoteButtonMode = mode;
    _publishState();
  }

  Future<void> setMetadata(BackgroundAudioMetadata metadata) async {
    _metadata = metadata;
    await leafResolver?.prepare(metadata.bookId);
    final leaf = _leaf(metadata);
    final item = BackgroundAudioMetadataMapper.toMediaItem(metadata).copyWith(
      title:
          leaf?.title ??
          BackgroundAudioMetadataMapper.toMediaItem(metadata).title,
      duration: leaf?.duration ?? _chapterDuration(metadata),
    );
    // MediaItem equality only checks the ID. A chapter can finish or acquire
    // its real title while the system player still has the same track selected.
    final previous = mediaItem.value;
    if (previous?.id == item.id &&
        previous?.title == item.title &&
        previous?.album == item.album &&
        previous?.artist == item.artist &&
        previous?.artUri == item.artUri &&
        previous?.duration == item.duration) {
      return;
    }
    mediaItem.add(item);
    _publishState();
  }

  /// Starts the narration of the current book when nothing is queued yet, like the mini
  /// player's Play. Remote Play (car, headphones, lock screen, MPRIS) otherwise has nothing to
  /// resume and would be ignored.
  Future<void> Function()? startNarration;

  /// A seek or skip that came from outside the app (lock screen, headphones, car, MPRIS): explicit
  /// playback navigation, so the reader follows the narration again.
  void Function()? onRemoteJump;

  @override
  Future<void> play() async {
    final start = startNarration;
    // Starting the narration takes a whole synthesis and the player's play() completes only when
    // playback stops: a remote command (MPRIS reply, MediaSession) must not wait for either.
    // State changes republish on their own.
    final started = !player.hasQueuedAudio && start != null
        ? start()
        : player.play();
    unawaited(
      started.catchError((Object error) {
        debugPrint('Remote play failed: $error');
      }),
    );
    _publishState();
  }

  @override
  Future<void> pause() async {
    await player.pause();
    _publishState();
  }

  @override
  Future<void> seek(Duration position) async {
    onRemoteJump?.call();
    // The system scrubber spans the narrated entry, not the whole chapter audio.
    final metadata = _metadata;
    final leaf = metadata == null ? null : _leaf(metadata);
    await player.seek(leaf == null ? position : leaf.start + position);
    _publishState();
  }

  @override
  Future<void> fastForward() async {
    onRemoteJump?.call();
    player.skipForward();
    _publishState();
  }

  @override
  Future<void> rewind() async {
    onRemoteJump?.call();
    player.skipBackward();
    _publishState();
  }

  @override
  Future<void> skipToNext() async {
    onRemoteJump?.call();
    // Head units that only know track commands still get the user's choice (REMOTE-BUTTON-MODE).
    if (_remoteButtonMode == RemoteButtonMode.seconds) {
      player.skipForward();
    } else {
      player.nextChapter();
    }
    _publishState();
  }

  @override
  Future<void> skipToPrevious() async {
    onRemoteJump?.call();
    if (_remoteButtonMode == RemoteButtonMode.seconds) {
      player.skipBackward();
    } else {
      player.previousChapter();
    }
    _publishState();
  }

  @override
  Future<void> setSpeed(double speed) async {
    await player.setSpeed(speed);
    _publishState();
  }

  @override
  Future<void> stop() async {
    await player.pause();
    await player.seek(Duration.zero);
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
        updatePosition: Duration.zero,
      ),
    );
  }

  /// The contents entry narrated now (never its parent), from converter-core; null when the
  /// book has none or the player is on another chapter than [metadata].
  NarratedLeaf? _leaf(BackgroundAudioMetadata metadata) {
    final resolver = leafResolver;
    if (resolver == null || player.currentBookId != metadata.bookId) {
      return null;
    }
    final playerIndex = player.currentIndexValue;
    final index = playerIndex == null
        ? -1
        : player.chapterIndexForPlayerIndex(playerIndex);
    final chapters = player.chapters;
    if (index < 0 || index >= chapters.length) return null;
    final chapter = chapters[index];
    if (metadata.chapterIndex != null &&
        chapter.index != metadata.chapterIndex) {
      return null;
    }
    final seconds = effectiveChapterDurationSeconds(
      player,
      chapter,
      core: _core,
    );
    if (seconds <= 0) return null;
    return resolver.resolve(
      bookId: metadata.bookId,
      chapter: chapter,
      positionSeconds: player.positionSeconds,
      durationSeconds: seconds,
    );
  }

  Duration? _chapterDuration(BackgroundAudioMetadata metadata) {
    if (player.currentBookId != null &&
        player.currentBookId != metadata.bookId) {
      return metadata.duration;
    }
    final playerIndex = player.currentIndexValue;
    final index = playerIndex == null
        ? -1
        : player.chapterIndexForPlayerIndex(playerIndex);
    final chapters = player.chapters;
    final chapter = index >= 0 && index < chapters.length
        ? chapters[index]
        : null;
    if (metadata.chapterIndex != null &&
        chapter?.index != metadata.chapterIndex) {
      return metadata.duration;
    }
    final seconds = effectiveChapterDurationSeconds(
      player,
      chapter,
      core: _core,
    );
    return seconds > 0
        ? Duration(milliseconds: (seconds * 1000).round())
        : metadata.duration;
  }

  void _publishState({bool onlyIfChanged = false}) {
    if (_disposed) return;
    final metadata = _metadata;
    final leaf = metadata == null ? null : _leaf(metadata);
    final currentDuration =
        leaf?.duration ??
        (metadata == null ? null : _chapterDuration(metadata));
    final active = player.wantsToPlay;
    final key = (
      player.phase,
      player.isPlaying,
      active,
      player.speed,
      player.currentIndexValue,
      _remoteButtonMode,
      currentDuration,
      leaf?.title,
    );
    if (onlyIfChanged && key == _publishedKey) return;
    _publishedKey = key;
    _jumps.markPublished(
      Duration(milliseconds: (player.positionSeconds * 1000).round()),
    );
    final processingState = switch (player.phase) {
      PlaybackPhase.loading => AudioProcessingState.loading,
      PlaybackPhase.buffering => AudioProcessingState.buffering,
      // Keep the foreground service alive across chapter boundaries while
      // streaming synthesizes the next chapter, and during transient reloads.
      PlaybackPhase.completed =>
        active
            ? AudioProcessingState.buffering
            : AudioProcessingState.completed,
      PlaybackPhase.failed => AudioProcessingState.error,
      PlaybackPhase.playing ||
      PlaybackPhase.paused => AudioProcessingState.ready,
      PlaybackPhase.idle =>
        active ? AudioProcessingState.loading : AudioProcessingState.idle,
    };
    final state = PlaybackState(
      controls: [
        if (_remoteButtonMode == RemoteButtonMode.seconds)
          MediaControl.rewind
        else
          MediaControl.skipToPrevious,
        active ? MediaControl.pause : MediaControl.play,
        MediaControl.stop,
        if (_remoteButtonMode == RemoteButtonMode.seconds)
          MediaControl.fastForward
        else
          MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 3],
      processingState: processingState,
      playing: active,
      updatePosition:
          leaf?.elapsed ??
          Duration(milliseconds: (player.positionSeconds * 1000).round()),
      bufferedPosition: Duration.zero,
      speed: player.speed,
      queueIndex: player.currentIndexValue,
    );
    playbackState.add(state);
    final currentItem = mediaItem.value;
    final leafTitle = leaf?.title;
    if (currentItem != null &&
        (currentItem.duration != currentDuration ||
            (leafTitle != null && currentItem.title != leafTitle))) {
      mediaItem.add(
        currentItem.copyWith(
          duration: currentDuration,
          title: leafTitle ?? currentItem.title,
        ),
      );
    }
    final store = _snapshotStore;
    if (metadata != null && store != null) {
      final totalMilliseconds = currentDuration?.inMilliseconds ?? 0;
      final position = player.positionSeconds;
      unawaited(
        store.save(
          WidgetPlaybackSnapshot(
            bookId: metadata.bookId,
            title: metadata.bookTitle,
            chapter: metadata.chapterTitle,
            position: position,
            duration: totalMilliseconds / 1000,
            isPlaying: player.isPlaying,
            progress: totalMilliseconds > 0
                ? (position * 1000 / totalMilliseconds).clamp(0.0, 1.0)
                : 0,
          ),
        ),
      );
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _changes.cancel();
    await player.dispose();
  }
}
