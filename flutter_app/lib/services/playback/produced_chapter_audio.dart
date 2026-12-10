import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:just_audio/just_audio.dart';

import 'growing_chapter_audio_source.dart';

/// Seekable copies of chapters that are still being synthesized: a live stream cannot be
/// sought, so a rewind or a platform reload plays the audio produced so far from a snapshot
/// that is handed over to the finished file once it exists.
final class ProducedChapterAudio {
  ProducedChapterAudio(this._player, this._updateQueue);

  final AudioPlayer _player;

  /// Serializes changes to the player's queue with the service's other queue updates.
  final Future<void> Function(Future<void> Function() update) _updateQueue;

  /// Seekable stand-ins for growing chapters, each with the live source it was copied from.
  final Map<AudioSource, ({GrowingChapterAudioSource live, int chunks})>
  _producedAudio = {};
  Directory? _producedDirectory;

  /// The live source [source] was copied from, when it is one of these copies.
  GrowingChapterAudioSource? liveOf(AudioSource? source) =>
      _producedAudio[source]?.live;

  void clear() => _producedAudio.clear();

  /// Deletes every copy; the player no longer plays any of them.
  void dispose() {
    final produced = _producedDirectory;
    if (produced != null && produced.existsSync()) {
      produced.deleteSync(recursive: true);
    }
    _producedAudio.clear();
  }

  /// Whether [playerIndex] already holds a seekable copy that reaches [target].
  bool isInside(int playerIndex, Duration target) {
    if (playerIndex != _player.currentIndex ||
        playerIndex >= _player.sequence.length ||
        !_producedAudio.containsKey(_player.sequence[playerIndex])) {
      return false;
    }
    final duration = _player.duration;
    return duration != null && target < duration;
  }

  /// A live stream cannot be sought: a rewind plays the audio produced so far from a seekable
  /// copy instead. False when [playerIndex] is not a chapter that is still growing.
  Future<bool> use(int playerIndex) async {
    if (playerIndex < 0 || playerIndex >= _player.sequence.length) return false;
    final source = _player.sequence[playerIndex];
    if (_producedAudio.containsKey(source)) return true;
    if (source is! LiveChapterAudioSource ||
        source.live.isComplete ||
        source.live.chunkCount == 0) {
      return false;
    }
    final copy = await _produced(source.live);
    if (!await _replaceSource(source, copy, _player.position)) return false;
    _startFollowing(copy);
    return true;
  }

  void _startFollowing(AudioSource copy) => unawaited(
    _followProducedAudio(copy).catchError((Object error) {
      debugPrint('AudioPlayer: produced audio follow failed: $error');
    }),
  );

  /// The platform player is starting the playing stream over: continue from a seekable copy at
  /// the position it had, which is read before the restart moves it.
  Future<void> keepPositionOnReload(GrowingChapterAudioSource live) async {
    final index = _player.currentIndex;
    if (index == null || index >= _player.sequence.length) return;
    final playing = _player.sequence[index];
    if (playing is! LiveChapterAudioSource || !identical(playing.live, live)) {
      return;
    }
    final position = _player.position;
    if (position < const Duration(seconds: 1) ||
        live.hasFailed ||
        live.chunkCount == 0) {
      return;
    }
    final path = live.completedPath;
    final copy = path != null
        ? AudioSource.uri(Uri.file(path))
        : await _produced(live);
    if (await _replaceSource(playing, copy, position) && path == null) {
      _startFollowing(copy);
    }
  }

  Future<AudioSource> _produced(GrowingChapterAudioSource live) async {
    final directory = _producedDirectory ??= await Directory.systemTemp
        .createTemp('epub2mp3-produced-');
    final chunks = live.chunkCount;
    final file = await live.snapshot(await directory.createTemp('chapter-'));
    final copy = AudioSource.uri(Uri.file(file.path));
    _producedAudio[copy] = (live: live, chunks: chunks);
    return copy;
  }

  /// Removes a snapshot nothing plays any more; each one is a full copy of the chapter so far.
  void _discardProduced(AudioSource copy) {
    _producedAudio.remove(copy);
    if (copy is! UriAudioSource) return;
    try {
      File.fromUri(copy.uri).parent.deleteSync(recursive: true);
    } on FileSystemException {
      // The directory is removed with the rest in dispose().
    }
  }

  Future<bool> _replaceSource(
    AudioSource from,
    AudioSource to,
    Duration position,
  ) async {
    var replaced = false;
    await _updateQueue(() async {
      final sources = List<AudioSource>.of(_player.audioSources);
      final index = sources.indexOf(from);
      if (index < 0) return;
      sources[index] = to;
      final current = _player.currentIndex;
      await _player.setAudioSources(
        sources,
        initialIndex: current,
        initialPosition: current == index ? position : _player.position,
      );
      replaced = true;
    });
    return replaced;
  }

  /// Hands the copy over to the finished file. If playback reaches the end of the copy first,
  /// it continues from there in a longer one once more audio exists.
  Future<void> _followProducedAudio(AudioSource copy) async {
    while (_player.sequence.contains(copy)) {
      final entry = _producedAudio[copy];
      if (entry == null) return;
      final live = entry.live;
      if (live.hasFailed) return;
      final path = live.completedPath;
      if (path != null) {
        if (await _replaceSource(
          copy,
          AudioSource.uri(Uri.file(path)),
          _player.position,
        )) {
          _discardProduced(copy);
        }
        return;
      }
      if (live.isComplete) return;
      final ranOut = _player.processingState == ProcessingState.completed;
      if (ranOut && live.chunkCount > entry.chunks) {
        final end = _player.duration ?? _player.position;
        final longer = await _produced(live);
        if (!await _replaceSource(copy, longer, end)) {
          _discardProduced(longer);
          return;
        }
        _discardProduced(copy);
        copy = longer;
        continue;
      }
      await Future.any<Object?>([
        live.changed,
        if (!ranOut)
          _player.processingStateStream.firstWhere(
            (state) => state == ProcessingState.completed,
            orElse: () => ProcessingState.idle,
          ),
      ]);
    }
  }
}
