import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Id3TagNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.UintPtr,
);
typedef _Id3TagDart = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Uint8>, int);
typedef _JsonNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _NoArgumentJsonNative = ffi.Pointer<Utf8> Function();
typedef _ReadingProgressNative = ffi.Int32 Function(
  ffi.Int32,
  ffi.Int32,
  ffi.Int32,
  ffi.Int32,
);
typedef _ReadingProgressDart = int Function(int, int, int, int);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _FreeDart = void Function(ffi.Pointer<Utf8>);

/// Where the converter library of this platform lives. Android loads it with the app;
/// `EPUB2MP3_CONVERTER_FFI` overrides it (tests, development builds).
String converterLibraryPath() {
  final override = Platform.environment['EPUB2MP3_CONVERTER_FFI'];
  if (override != null && override.isNotEmpty) return override;
  if (Platform.isAndroid) return 'libconverter_ffi.so';
  final executableDirectory = File(Platform.resolvedExecutable).parent.path;
  if (Platform.isWindows) return '$executableDirectory/converter_ffi.dll';
  if (Platform.isMacOS) return 'libconverter_ffi.dylib';
  return '$executableDirectory/lib/libconverter_ffi.so';
}

/// Where a later sentence of a streamed chunk starts: a chapter scalar offset and the seconds
/// into the chunk's own audio.
class ChunkMark {
  const ChunkMark({required this.sourceOffset, required this.audioStart});

  final int sourceOffset;
  final double audioStart;
}

/// What one streamed playback chunk speaks, in Unicode scalars of the chapter.
class ChunkAnchor {
  const ChunkAnchor({
    required this.sourceOffset,
    required this.sourceLength,
    this.marks = const [],
  });

  final int sourceOffset;
  final int sourceLength;

  /// Ascending in both values; empty when the audio does not say.
  final List<ChunkMark> marks;

  /// The converter's anchor JSON; null when it is not a version 1 anchor.
  static ChunkAnchor? fromJson(Object? value) {
    if (value is! Map || value['version'] != 1) return null;
    final offset = value['sourceOffset'];
    final length = value['sourceLength'];
    if (offset is! int || offset < 0 || length is! int || length <= 0) {
      return null;
    }
    return ChunkAnchor(
      sourceOffset: offset,
      sourceLength: length,
      marks: _marks(value['marks'], offset, offset + length),
    );
  }

  /// All of the list or nothing: it must ascend in both values, inside the chunk.
  static List<ChunkMark> _marks(Object? value, int start, int end) {
    if (value is! List) return const [];
    final marks = <ChunkMark>[];
    var offset = start;
    var seconds = 0.0;
    for (final mark in value) {
      if (mark is! Map) return const [];
      final nextOffset = mark['sourceOffset'];
      final nextSeconds = mark['audioStart'];
      if (nextOffset is! int ||
          nextOffset <= offset ||
          nextOffset >= end ||
          nextSeconds is! num ||
          !nextSeconds.isFinite ||
          nextSeconds <= seconds) {
        return const [];
      }
      offset = nextOffset;
      seconds = nextSeconds.toDouble();
      marks.add(ChunkMark(sourceOffset: offset, audioStart: seconds));
    }
    return marks;
  }
}

/// Which chapter text each stretch of an audio file speaks, in playing order.
class NarrationTimeline {
  const NarrationTimeline._();

  /// The converter's timeline JSON; null when it is not a usable version 1 timeline.
  static NarrationTimeline? fromJson(Object? value) => null;

  /// The chapter scalar offset narrated [seconds] into the file.
  int? sourceOffsetAt(double seconds, {double? fileSeconds}) => null;
}

/// Shared converter-core readers for MP3 word timing, streamed chunk anchors,
/// and the placement of PDF pages on the narration.
class ConverterCoreJson {
  ConverterCoreJson(ffi.DynamicLibrary library)
    : _alignment = library.lookupFunction<_Id3TagNative, _Id3TagDart>(
        'converter_speech_alignment_json_v1',
      ),
      _chunkAnchor = library.providesSymbol('converter_chunk_anchor_json_v1')
          ? library.lookupFunction<_Id3TagNative, _Id3TagDart>(
              'converter_chunk_anchor_json_v1',
            )
          : null,
      _audioState = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_chapter_audio_state_json_v1',
      ),
      _readingMap = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_pdf_reading_map_json_v1',
      ),
      _downloads = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_chapter_downloads_json_v1',
      ),
      _queue = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_conversion_queue_json_v1',
      ),
      _recentOrder = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_library_recent_order_json_v1',
      ),
      _chapterDurationEstimates =
          library.providesSymbol('converter_chapter_duration_estimates_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_chapter_duration_estimates_json_v1',
            )
          : null,
      _readingProgress = library.providesSymbol('converter_library_reading_progress_percent_v1')
          ? library.lookupFunction<_ReadingProgressNative, _ReadingProgressDart>(
              'converter_library_reading_progress_percent_v1',
            )
          : null,
      _resumeRewind = library.providesSymbol('converter_playback_resume_rewind_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_playback_resume_rewind_json_v1',
            )
          : null,
      _resumeRewindOptions =
          library.providesSymbol('converter_playback_resume_rewind_options_json_v1')
          ? library.lookupFunction<_NoArgumentJsonNative, _NoArgumentJsonNative>(
              'converter_playback_resume_rewind_options_json_v1',
            )
          : null,
      _free = library.lookupFunction<_FreeNative, _FreeDart>(
        'converter_string_free',
      );

  final _Id3TagDart _alignment;
  final _Id3TagDart? _chunkAnchor;
  final _JsonNative _readingMap;
  final _JsonNative _audioState;
  final _JsonNative _downloads;
  final _JsonNative _queue;
  final _JsonNative _recentOrder;
  final _JsonNative? _chapterDurationEstimates;
  final _ReadingProgressDart? _readingProgress;
  final _JsonNative? _resumeRewind;
  final _NoArgumentJsonNative? _resumeRewindOptions;
  final _FreeDart _free;

  static ConverterCoreJson? _shared;

  /// The library of this platform, opened on first use.
  static ConverterCoreJson get shared => _shared ??= ConverterCoreJson(
    ffi.DynamicLibrary.open(converterLibraryPath()),
  );

  /// Replaces [shared] (tests); null restores the platform library.
  static set shared(ConverterCoreJson? value) => _shared = value;

  /// Whether [shared] can be opened here.
  static bool get available {
    try {
      shared;
      return true;
    } on Object {
      return false;
    }
  }

  /// The validated passages of the whole ID3 tag [tag], or null when it carries no valid timing.
  List<Map<String, dynamic>>? speechAlignment(Uint8List tag) {
    final value = _readId3Tag(tag, _alignment);
    if (value is! List) return null;
    return [
      for (final passage in value)
        if (passage is Map) Map<String, dynamic>.from(passage),
    ];
  }

  /// The source anchor of a whole leading ID3 tag, if the converter can read it.
  ChunkAnchor? chunkAnchor(Uint8List tag) {
    final reader = _chunkAnchor;
    if (reader == null) return null;
    return ChunkAnchor.fromJson(_readId3Tag(tag, reader));
  }

  /// The narration timeline of a whole leading ID3 tag.
  NarrationTimeline? narrationTimeline(Uint8List tag) => null;

  Object? _readId3Tag(Uint8List tag, _Id3TagDart reader) {
    if (tag.isEmpty) return null;
    final bytes = malloc<ffi.Uint8>(tag.length);
    try {
      bytes.asTypedList(tag.length).setAll(0, tag);
      final json = _take(reader(bytes, tag.length));
      return json == null ? null : jsonDecode(json);
    } finally {
      malloc.free(bytes);
    }
  }

  /// The per-chapter audio state of a persisted conversion record.
  Map<String, dynamic> chapterAudioState(Map<String, dynamic> job) =>
      _callJson(_audioState, job, 'conversion record');

  /// The response of `converter_pdf_reading_map_json_v1` for [request].
  Map<String, dynamic> pdfReadingMap(Map<String, dynamic> request) =>
      _callJson(_readingMap, request, 'PDF reading map request');

  /// The response of `converter_chapter_downloads_json_v1` for `{events: [...]}`.
  Map<String, dynamic> chapterDownloads(Map<String, dynamic> request) =>
      _callJson(_downloads, request, 'chapter download events');

  /// The response of `converter_conversion_queue_json_v1` for `{state?, events: [...]}`.
  Map<String, dynamic> conversionQueue(Map<String, dynamic> request) =>
      _callJson(_queue, request, 'conversion queue events');

  /// The response of `converter_library_recent_order_json_v1` for
  /// `{books: [{id, addedAt, lastOpenedAt?, lastPlayedAt?}]}`: `{ids, lastReadAt}`.
  Map<String, dynamic> libraryRecentOrder(Map<String, dynamic> request) =>
      _callJson(_recentOrder, request, 'library recent order request');

  /// The response of `converter_chapter_duration_estimates_json_v1` for
  /// `{chapters: [{index?, text?, chars?, textOffset?}]}`, or null when the
  /// loaded library predates this symbol.
  Map<String, dynamic>? chapterDurationEstimates(Map<String, dynamic> request) {
    final call = _chapterDurationEstimates;
    if (call == null) return null;
    return _callJson(call, request, 'chapter duration estimates request');
  }

  /// Whole-book percentage, or null for an invalid position or an older library.
  int? libraryReadingProgressPercent(int index, int total, int offset, int length) {
    final percent = _readingProgress?.call(index, total, offset, length);
    return percent == -1 ? null : percent;
  }

  /// The response of `converter_playback_resume_rewind_json_v1` for one resume
  /// `{pausedAtMs?, nowMs, positionSeconds, shortRewindSeconds?, longRewindSeconds?}`:
  /// `{pause, rewindSeconds, positionSeconds}`. Null with an older library.
  Map<String, dynamic>? playbackResumeRewind(Map<String, dynamic> request) {
    final call = _resumeRewind;
    return call == null ? null : _callJson(call, request, 'resume rewind request');
  }

  /// The rewind choices, defaults and pause thresholds:
  /// `{options, shortRewindSeconds, longRewindSeconds, shortPauseSeconds, longPauseSeconds}`.
  /// Null with an older library.
  Map<String, dynamic>? playbackResumeRewindOptions() {
    final call = _resumeRewindOptions;
    final json = call == null ? null : _take(call());
    return json == null ? null : Map<String, dynamic>.from(jsonDecode(json) as Map);
  }

  Map<String, dynamic> _callJson(
    _JsonNative call,
    Map<String, dynamic> request,
    String what,
  ) {
    final text = jsonEncode(request).toNativeUtf8();
    try {
      final json = _take(call(text));
      if (json == null) {
        throw StateError('converter-core rejected the $what');
      }
      return Map<String, dynamic>.from(jsonDecode(json) as Map);
    } finally {
      malloc.free(text);
    }
  }

  String? _take(ffi.Pointer<Utf8> result) {
    if (result == ffi.nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      _free(result);
    }
  }
}
