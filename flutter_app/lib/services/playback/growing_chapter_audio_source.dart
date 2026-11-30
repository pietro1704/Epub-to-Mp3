import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../features/playback/streamed_chunk_metadata.dart';
import '../conversion/converter_core_json.dart';

part 'live_chapter_server.dart';

/// One MP3 stream whose immutable, ordered files are published by Rust.
// just_audio exposes incremental encoded audio through this documented API.
// ignore: experimental_member_use
class GrowingChapterAudioSource extends StreamAudioSource {
  GrowingChapterAudioSource(this.requestId);
  final String requestId;

  /// Path, streamed length and the leading bytes left out of the stream.
  final List<(String, int, int)> _chunks = [];
  Completer<void> _changed = Completer<void>();
  final Completer<void> _finished = Completer<void>();
  bool _closed = false;
  Object? _failure;
  int _length = 0;
  final List<StreamedChunkMetadata?> _metadata = [];
  String? _completedPath;

  bool get isComplete => _closed;

  Future<LiveChapterAudioSource>? _playerSource;

  /// The one queue item that plays this chapter while it grows.
  Future<LiveChapterAudioSource> playerSource() =>
      _playerSource ??= _LiveChapterServer.publish(this)
          .then((uri) => LiveChapterAudioSource._(uri, this));

  /// Called when the player asks for a stream it already opened from the first byte again. A live
  /// stream cannot be resumed, so the player starts it over and loses its position.
  void Function()? onReload;
  bool _served = false;

  /// Synthesis stopped before the chapter finished (cancelled or failed): it cannot be played.
  bool get hasFailed => _failure != null;
  Future<void> get finished => _finished.future;
  int get chunkCount => _chunks.length;
  String? get completedPath => _completedPath;

  Future<void> append(int index, String path) async {
    if (_closed || index < _chunks.length) return;
    if (index != _chunks.length) throw StateError('MP3 chunk order mismatch');
    final length = await File(path).length();
    if (_closed) return;
    if (length == 0) throw StateError('Empty MP3 chunk');
    final bytes = await File(path).readAsBytes();
    // A decoder takes a tag between frames as a broken frame; mpv then fails.
    final skip = index == 0 ? 0 : leadingTagLength(bytes) ?? 0;
    final metadata = _readMetadata(bytes);
    if (_closed || index != _chunks.length) return;
    _metadata.add(metadata);
    _chunks.add((path, length - skip, skip));
    _length += length - skip;
    _signal();
  }

  /// Without its metadata a chunk still plays; only the text estimate is lost.
  static StreamedChunkMetadata? _readMetadata(Uint8List bytes) {
    try {
      return StreamedChunkMetadata.parse(
        bytes,
        readAnchor: (tag) => ConverterCoreJson.shared.chunkAnchor(tag),
      );
    } catch (error) {
      debugPrint('Chunk anchor unavailable: $error');
      return null;
    }
  }

  /// The chapter scalar offset estimated at [position] of this stream, advancing at an even
  /// speed between the known points of each chunk: its ends and its sentence marks. Null when the chunks up to there do not say.
  int? sourceOffsetAt(Duration position) {
    var remaining = position.inMicroseconds / Duration.microsecondsPerSecond;
    if (remaining < 0) return null;
    for (final metadata in _metadata) {
      if (metadata == null) return null;
      if (remaining < metadata.durationSeconds) {
        final anchor = metadata.anchor;
        if (anchor == null) return null;
        return _offsetInChunk(anchor, remaining, metadata.durationSeconds);
      }
      remaining -= metadata.durationSeconds;
    }
    return null;
  }

  static int _offsetInChunk(
    ChunkAnchor anchor,
    double seconds,
    double duration,
  ) {
    var fromOffset = anchor.sourceOffset;
    var fromSeconds = 0.0;
    var toOffset = anchor.sourceOffset + anchor.sourceLength;
    var toSeconds = duration;
    for (final mark in anchor.marks) {
      if (mark.audioStart >= duration) break;
      if (mark.audioStart > seconds) {
        toOffset = mark.sourceOffset;
        toSeconds = mark.audioStart;
        break;
      }
      fromOffset = mark.sourceOffset;
      fromSeconds = mark.audioStart;
    }
    final fraction = (seconds - fromSeconds) / (toSeconds - fromSeconds);
    return fromOffset +
        (fraction * (toOffset - fromOffset)).floor().clamp(
          0,
          toOffset - fromOffset - 1,
        );
  }

  void complete({String? completedPath}) {
    if (_closed) return;
    _completedPath = completedPath;
    _closed = true;
    _finished.complete();
    _signal();
  }

  void fail(Object error) {
    if (_closed) return;
    _failure = error;
    complete();
  }

  void _signal() {
    final previous = _changed;
    _changed = Completer<void>();
    previous.complete();
  }

  /// Completes at the next published chunk, or when synthesis ends.
  Future<void> get changed => _closed ? _finished.future : _changed.future;

  /// A finite copy of the audio published so far. It starts where the stream starts, so its
  /// positions are the stream's own, and being a plain file it can be sought.
  Future<File> snapshot(Directory directory) async {
    final chunks = List.of(_chunks);
    final file = File('${directory.path}/produced-${chunks.length}.mp3');
    final sink = file.openWrite();
    try {
      for (final chunk in chunks) {
        await sink.addStream(File(chunk.$1).openRead(chunk.$3));
      }
    } finally {
      await sink.close();
    }
    return file;
  }

  Future<void> waitForSeek() async {
    await finished;
    if (_failure != null) throw _failure!;
  }

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    // just_audio's proxy requires known lengths for range responses.
    if (start != null && start > 0 || end != null) await waitForSeek();
    final offset = start ?? 0;
    if (offset == 0 && end == null) {
      if (_served) onReload?.call();
      _served = true;
    }
    if (offset < 0 || end != null && end < offset) {
      throw RangeError('Invalid audio range');
    }
    final bounded = _closed;
    if (_failure != null) throw _failure!;
    if (bounded && (offset > _length || end != null && end > _length)) {
      throw RangeError('Requested audio range exceeds the completed chapter');
    }
    // ignore: experimental_member_use
    return StreamAudioResponse(
      rangeRequestsSupported: bounded,
      sourceLength: bounded ? _length : null,
      contentLength: bounded ? (end ?? _length) - offset : null,
      offset: bounded ? offset : null,
      contentType: 'audio/mpeg',
      stream: _read(offset, end),
    );
  }

  Stream<List<int>> _read(int offset, int? end) async* {
    var position = offset;
    while (true) {
      if (_failure != null) throw _failure!;
      final changed = _changed.future;
      var chunkStart = 0;
      for (final chunk in List.of(_chunks)) {
        final chunkEnd = chunkStart + chunk.$2;
        if (position < chunkEnd && (end == null || position < end)) {
          final localStart = position > chunkStart ? position - chunkStart : 0;
          final localEnd = end != null && end < chunkEnd
              ? end - chunkStart
              : chunk.$2;
          await for (final bytes in File(
            chunk.$1,
          ).openRead(chunk.$3 + localStart, chunk.$3 + localEnd)) {
            if (_failure != null) throw _failure!;
            position += bytes.length;
            yield bytes;
          }
        }
        chunkStart = chunkEnd;
      }
      if (end != null && position >= end || _closed && position >= _length) {
        return;
      }
      await changed;
    }
  }
}

/// Hands the stream to its consumer without holding back later chunks: a player
/// may get ready only after more audio, or the end of the stream, arrived.
class FirstAudioDelivery {
  Future<void> _done = Future.value();
  bool started = false;
  Object? error;
  StackTrace? _stackTrace;

  void start(
    Future<void> Function() consume,
    FutureOr<void> Function(Object error) onError,
  ) {
    started = true;
    _done = Future.sync(consume).catchError((Object cause, StackTrace trace) {
      error = cause;
      _stackTrace = trace;
      return onError(cause);
    });
  }

  /// Waits for the consumer and rethrows what it failed with.
  Future<void> join() async {
    await _done;
    throwIfFailed();
  }

  void throwIfFailed() {
    final cause = error;
    if (cause != null) Error.throwWithStackTrace(cause, _stackTrace!);
  }
}
