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
typedef _FollowTargetNative = ffi.Int32 Function(
  ffi.Bool,
  ffi.Int32,
  ffi.Int32,
  ffi.Bool,
);
typedef _FollowTargetDart = int Function(bool, int, int, bool);
typedef _PlaybackClockNative = ffi.Double Function(ffi.Double, ffi.Double);
typedef _PlaybackClockDart = double Function(double, double);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _FreeDart = void Function(ffi.Pointer<Utf8>);
typedef _LogOpenNative = ffi.Int32 Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _LogOpenDart = int Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _LogAppendNative = ffi.Int32 Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _LogAppendDart = int Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _LogFlushNative = ffi.Int32 Function();
typedef _LogFlushDart = int Function();

/// Where the converter library of this platform lives. `EPUB2MP3_CONVERTER_FFI` (or its older
/// alias `EPUBTOMP3_CONVERTER_FFI`) overrides it (tests, development builds). Every caller in the
/// process resolves the same library through this one function.
String converterLibraryPath() => resolveConverterLibraryPath(
  environment: Platform.environment,
  platform: Platform.isAndroid
      ? 'android'
      : Platform.isWindows
      ? 'windows'
      : Platform.isMacOS
      ? 'macos'
      : 'linux',
  executableDirectory: () => File(Platform.resolvedExecutable).parent.path,
);

/// The precedence behind [converterLibraryPath], with the platform injected for tests.
String resolveConverterLibraryPath({
  required Map<String, String> environment,
  required String platform,
  required String Function() executableDirectory,
}) {
  for (final name in const [
    'EPUB2MP3_CONVERTER_FFI',
    'EPUBTOMP3_CONVERTER_FFI',
  ]) {
    final override = environment[name];
    if (override != null && override.isNotEmpty) return override;
  }
  return switch (platform) {
    'android' => 'libconverter_ffi.so',
    'windows' => '${executableDirectory()}/converter_ffi.dll',
    'macos' => 'libconverter_ffi.dylib',
    _ => '${executableDirectory()}/lib/libconverter_ffi.so',
  };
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
    this.holdsEnd = false,
  });

  final int sourceOffset;
  final int sourceLength;

  /// Ascending in both values; empty when the audio does not say.
  final List<ChunkMark> marks;

  /// A narrated footnote has no text of its own at this point of the chapter: the range is the
  /// text spoken just before it, whose end is held while the note is read.
  final bool holdsEnd;

  /// The converter's anchor JSON; null when it is not a version 1 anchor.
  static ChunkAnchor? fromJson(Object? value) =>
      value is Map && value['version'] == 1 ? _range(value) : null;

  /// The text range of an anchor or of one stretch of a narration timeline.
  static ChunkAnchor? _range(Map value) {
    final offset = value['sourceOffset'];
    final length = value['sourceLength'];
    if (offset is! int || offset < 0 || length is! int || length <= 0) {
      return null;
    }
    final note = value['note'] is Map;
    return ChunkAnchor(
      sourceOffset: offset,
      sourceLength: length,
      marks: note ? const [] : _marks(value['marks'], offset, offset + length),
      holdsEnd: note,
    );
  }

  /// The chapter scalar offset reached [seconds] into the [duration] seconds of this chunk's
  /// audio, advancing at an even speed between its known points: its ends and its sentence marks.
  int offsetAt(double seconds, double duration) {
    if (holdsEnd) return sourceOffset + sourceLength - 1;
    var fromOffset = sourceOffset;
    var fromSeconds = 0.0;
    var toOffset = sourceOffset + sourceLength;
    var toSeconds = duration;
    for (final mark in marks) {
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

/// Which chapter text each stretch of an audio file speaks, in playing order: every paragraph,
/// pause and narrated note of a finished chapter file, or the single stretch of a streamed chunk.
/// Each stretch is timed by its own audio, so nothing before it can shift the text after it.
class NarrationTimeline {
  const NarrationTimeline._(this._spans);

  final List<({double audioStart, double? duration, ChunkAnchor text})> _spans;

  /// The converter's timeline JSON; null when it is not a usable version 1 timeline.
  static NarrationTimeline? fromJson(Object? value) {
    if (value is! Map || value['version'] != 1) return null;
    final list = value['spans'];
    if (list is! List || list.isEmpty) return null;
    final spans = <({double audioStart, double? duration, ChunkAnchor text})>[];
    for (final span in list) {
      if (span is! Map) return null;
      final start = span['audioStart'];
      final duration = span['duration'];
      final text = ChunkAnchor._range(span);
      if (start is! num ||
          !start.isFinite ||
          start < (spans.lastOrNull?.audioStart ?? 0) ||
          (duration != null &&
              (duration is! num || !duration.isFinite || duration <= 0)) ||
          text == null) {
        return null;
      }
      spans.add((
        audioStart: start.toDouble(),
        duration: (duration as num?)?.toDouble(),
        text: text,
      ));
    }
    return NarrationTimeline._(spans);
  }

  /// The chapter scalar offset narrated [seconds] into the file. Only the last stretch may run
  /// to the end of the file, [fileSeconds] long. Null before the first stretch.
  int? sourceOffsetAt(double seconds, {double? fileSeconds}) {
    if (!seconds.isFinite || seconds < 0) return null;
    var low = 0, high = _spans.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_spans[middle].audioStart <= seconds) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return null;
    final span = _spans[low - 1];
    final duration =
        span.duration ??
        (fileSeconds == null ? double.nan : fileSeconds - span.audioStart);
    // A stretch whose length is not known yet is still known to start here.
    if (!duration.isFinite || duration <= 0) return span.text.offsetAt(0, 1);
    // Between two stretches the end of the first is held.
    final into = seconds - span.audioStart;
    return span.text.offsetAt(into < duration ? into : duration, duration);
  }
}

/// Shared converter-core readers for MP3 word timing, streamed chunk anchors, narration
/// timelines and the placement of PDF pages on the narration.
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
      _narrationTimeline =
          library.providesSymbol('converter_narration_timeline_json_v1')
          ? library.lookupFunction<_Id3TagNative, _Id3TagDart>(
              'converter_narration_timeline_json_v1',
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
      _chapterProgress = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_conversion_chapter_progress_json_v1',
      ),
      _runningProgress = library.providesSymbol(
            'converter_running_progress_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_running_progress_json_v1',
            )
          : null,
      _epubDownloadCheck = library.providesSymbol(
            'converter_epub_download_check_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_epub_download_check_json_v1',
            )
          : null,
      _speedRead = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_playback_speed_read_json_v1',
      ),
      _speedWrite = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_playback_speed_write_json_v1',
      ),
      _recentOrder = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_library_recent_order_json_v1',
      ),
      _bookBackupExclusion =
          library.providesSymbol(
            'converter_library_book_backup_exclusion_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_library_book_backup_exclusion_json_v1',
            )
          : null,
      _libraryRestorePlan =
          library.providesSymbol('converter_library_restore_plan_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_library_restore_plan_json_v1',
            )
          : null,
      _chapterDurationEstimates =
          library.providesSymbol('converter_chapter_duration_estimates_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_chapter_duration_estimates_json_v1',
            )
          : null,
      _chapterRange = library.providesSymbol('converter_chapter_range_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_chapter_range_json_v1',
            )
          : null,
      _readerBook = library.providesSymbol('converter_reader_book_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_reader_book_json_v1',
            )
          : null,
      _readerScrollPlan =
          library.providesSymbol('converter_reader_scroll_plan_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_reader_scroll_plan_json_v1',
            )
          : null,
      _readingProgress =
          library.providesSymbol(
            'converter_library_reading_progress_percent_v1',
          )
          ? library
                .lookupFunction<_ReadingProgressNative, _ReadingProgressDart>(
                  'converter_library_reading_progress_percent_v1',
                )
          : null,
      _resumeRewind =
          library.providesSymbol('converter_playback_resume_rewind_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_playback_resume_rewind_json_v1',
            )
          : null,
      _resumeRewindOptions =
          library.providesSymbol(
            'converter_playback_resume_rewind_options_json_v1',
          )
          ? library
                .lookupFunction<_NoArgumentJsonNative, _NoArgumentJsonNative>(
                  'converter_playback_resume_rewind_options_json_v1',
                )
          : null,
      _readingSaveDecision =
          library.providesSymbol(
            'converter_reading_position_decide_save_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_reading_position_decide_save_json_v1',
            )
          : null,
      _readingRestoreTarget =
          library.providesSymbol(
            'converter_reading_position_restore_target_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_reading_position_restore_target_json_v1',
            )
          : null,
      _readingOpeningTarget =
          library.providesSymbol(
            'converter_reading_position_opening_target_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_reading_position_opening_target_json_v1',
            )
          : null,
      _playbackRestoreTarget =
          library.providesSymbol(
            'converter_playback_resume_restore_target_json_v1',
          )
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_playback_resume_restore_target_json_v1',
            )
          : null,
      _autoStart =
          library.providesSymbol('converter_playback_auto_start_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_playback_auto_start_json_v1',
            )
          : null,
      _nowPlayingLeaf =
          library.providesSymbol('converter_now_playing_leaf_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_now_playing_leaf_json_v1',
            )
          : null,
      _logOpen = library.providesSymbol('converter_device_log_open_v1')
          ? library.lookupFunction<_LogOpenNative, _LogOpenDart>(
              'converter_device_log_open_v1',
            )
          : null,
      _logAppend = library.providesSymbol('converter_device_log_append_v1')
          ? library.lookupFunction<_LogAppendNative, _LogAppendDart>(
              'converter_device_log_append_v1',
            )
          : null,
      _logFlush = library.providesSymbol('converter_device_log_flush_v1')
          ? library.lookupFunction<_LogFlushNative, _LogFlushDart>(
              'converter_device_log_flush_v1',
            )
          : null,
      _keepScreenOn = library.providesSymbol('converter_keep_screen_on_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_keep_screen_on_json_v1',
            )
          : null,
      _keepScreenOnOptions =
          library.providesSymbol('converter_keep_screen_on_options_json_v1')
          ? library
                .lookupFunction<_NoArgumentJsonNative, _NoArgumentJsonNative>(
                  'converter_keep_screen_on_options_json_v1',
                )
          : null,
      _playingBook = library.providesSymbol('converter_playing_book_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_playing_book_json_v1',
            )
          : null,
      _autoStartOptions =
          library.providesSymbol(
            'converter_playback_auto_start_options_json_v1',
          )
          ? library
                .lookupFunction<_NoArgumentJsonNative, _NoArgumentJsonNative>(
                  'converter_playback_auto_start_options_json_v1',
                )
          : null,
      _sentenceTiming =
          library.providesSymbol('converter_sentence_timing_json_v1')
          ? library.lookupFunction<_JsonNative, _JsonNative>(
              'converter_sentence_timing_json_v1',
            )
          : null,
      _followTarget = library.providesSymbol('converter_follow_target_page_v1')
          ? library.lookupFunction<_FollowTargetNative, _FollowTargetDart>(
              'converter_follow_target_page_v1',
            )
          : null,
      _playbackClock = library.providesSymbol('converter_playback_clock_seconds_v1')
          ? library.lookupFunction<_PlaybackClockNative, _PlaybackClockDart>(
              'converter_playback_clock_seconds_v1',
            )
          : null,
      _free = library.lookupFunction<_FreeNative, _FreeDart>(
        'converter_string_free',
      );

  final _Id3TagDart _alignment;
  final _Id3TagDart? _chunkAnchor;
  final _Id3TagDart? _narrationTimeline;
  final _JsonNative _readingMap;
  final _JsonNative? _readerScrollPlan;
  final _JsonNative? _readerBook;
  final _JsonNative _audioState;
  final _JsonNative _downloads;
  final _JsonNative _queue;
  final _JsonNative _chapterProgress;
  final _JsonNative? _runningProgress;
  final _JsonNative? _epubDownloadCheck;
  final _JsonNative _speedRead;
  final _JsonNative _speedWrite;
  final _JsonNative _recentOrder;
  final _JsonNative? _bookBackupExclusion;
  final _JsonNative? _libraryRestorePlan;
  final _JsonNative? _chapterDurationEstimates;
  final _JsonNative? _chapterRange;
  final _ReadingProgressDart? _readingProgress;
  final _JsonNative? _resumeRewind;
  final _NoArgumentJsonNative? _resumeRewindOptions;
  final _JsonNative? _readingSaveDecision;
  final _JsonNative? _readingRestoreTarget;
  final _JsonNative? _readingOpeningTarget;
  final _JsonNative? _playbackRestoreTarget;
  final _JsonNative? _autoStart;
  final _JsonNative? _nowPlayingLeaf;
  final _JsonNative? _playingBook;
  final _JsonNative? _keepScreenOn;
  final _NoArgumentJsonNative? _keepScreenOnOptions;
  final _LogOpenDart? _logOpen;
  final _LogAppendDart? _logAppend;
  final _LogFlushDart? _logFlush;
  final _NoArgumentJsonNative? _autoStartOptions;
  final _JsonNative? _sentenceTiming;
  final _FollowTargetDart? _followTarget;
  final _PlaybackClockDart? _playbackClock;
  final _FreeDart _free;

  static ConverterCoreJson? _shared;

  /// The library of this platform, opened on first use.
  static ConverterCoreJson get shared => _shared ??= ConverterCoreJson(
    ffi.DynamicLibrary.open(converterLibraryPath()),
  );

  /// Replaces [shared] (tests); null restores the platform library.
  static set shared(ConverterCoreJson? value) => _shared = value;

  /// [shared] when it can be opened here, otherwise null.
  static ConverterCoreJson? get sharedIfAvailable => available ? shared : null;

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

  /// The narration timeline of a whole leading ID3 tag: every stretch of a finished chapter
  /// file, or the single stretch of a streamed chunk. Null for audio that does not say.
  NarrationTimeline? narrationTimeline(Uint8List tag) {
    final reader = _narrationTimeline;
    if (reader == null) return null;
    return NarrationTimeline.fromJson(_readId3Tag(tag, reader));
  }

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

  /// The response of `converter_reader_scroll_plan_json_v1` for one `{op, ...}` request of the
  /// continuous-scroll model. Null with an older library.
  Map<String, dynamic>? readerScrollPlan(Map<String, dynamic> request) {
    final call = _readerScrollPlan;
    return call == null
        ? null
        : _callJson(call, request, 'reader scroll plan request');
  }

  /// The reader projection of the EPUB file at [path] (`converter_reader_book_json_v1`):
  /// chapters with their markup, CSS and inlined images, plus the nested contents. Null with an
  /// older library or when Rust cannot read the book.
  Map<String, dynamic>? readerBook(String path) {
    final call = _readerBook;
    if (call == null) return null;
    final text = path.toNativeUtf8();
    try {
      final json = _take(call(text));
      return json == null
          ? null
          : Map<String, dynamic>.from(jsonDecode(json) as Map);
    } finally {
      malloc.free(text);
    }
  }

  /// The response of `converter_pdf_reading_map_json_v1` for [request].
  Map<String, dynamic> pdfReadingMap(Map<String, dynamic> request) =>
      _callJson(_readingMap, request, 'PDF reading map request');

  /// The response of `converter_chapter_downloads_json_v1` for `{events: [...]}`.
  Map<String, dynamic> chapterDownloads(Map<String, dynamic> request) =>
      _callJson(_downloads, request, 'chapter download events');

  /// The response of `converter_conversion_chapter_progress_json_v1` for `{status, chapters, events}`.
  Map<String, dynamic> conversionChapterProgress(
    Map<String, dynamic> request,
  ) => _callJson(_chapterProgress, request, 'conversion chapter progress');

  /// converter-core's `running_progress`: the latest chapter progress of the running job in
  /// [log] as `{completed, total, fraction, chapterIndex?}`; null before one exists or when the
  /// library predates it.
  Map<String, dynamic>? runningProgress(String log) {
    final call = _runningProgress;
    if (call == null) return null;
    final text = jsonEncode({'log': log}).toNativeUtf8();
    try {
      final json = _take(call(text));
      if (json == null) throw StateError('converter-core rejected the log');
      final answer = jsonDecode(json);
      return answer is Map ? Map<String, dynamic>.from(answer) : null;
    } finally {
      malloc.free(text);
    }
  }

  /// converter-core's strict acceptance policy for a downloaded EPUB: null when [path] is
  /// acceptable, else the reason; throws when the library predates the check.
  String? epubDownloadRejection(String path) {
    final call = _epubDownloadCheck;
    if (call == null) {
      throw StateError('The converter library cannot check downloaded EPUBs');
    }
    final answer = _callJson(call, {'path': path}, 'EPUB download check');
    return answer['ok'] == true ? null : answer['reason'] as String?;
  }

  /// `{speed, source}` of `converter_playback_speed_read_json_v1` for `{position, defaultSpeed}`.
  Map<String, dynamic> playbackSpeedRead(Map<String, dynamic> request) =>
      _callJson(_speedRead, request, 'playback speed read');

  /// `{position}` of `converter_playback_speed_write_json_v1` for `{position, speed}`; a speed
  /// outside 0.5..4.0 throws.
  Map<String, dynamic> playbackSpeedWrite(Map<String, dynamic> request) =>
      _callJson(_speedWrite, request, 'playback speed write');

  /// The response of `converter_conversion_queue_json_v1` for `{state?, events: [...]}`.
  Map<String, dynamic> conversionQueue(Map<String, dynamic> request) =>
      _callJson(_queue, request, 'conversion queue events');

  /// The response of `converter_library_recent_order_json_v1` for
  /// `{books: [{id, addedAt, lastOpenedAt?, lastPlayedAt?}]}`: `{ids, lastReadAt}`.
  Map<String, dynamic> libraryRecentOrder(Map<String, dynamic> request) =>
      _callJson(_recentOrder, request, 'library recent order request');

  /// Reads or updates the backup flag in one library entry's metadata.
  Map<String, dynamic>? libraryBookBackupExclusion(
    Map<String, dynamic> request,
  ) {
    final call = _bookBackupExclusion;
    return call == null
        ? null
        : _callJson(call, request, 'book backup exclusion');
  }

  /// What a backup restore brings back: `{books, skipped, positions, settings}` for
  /// `{manifest, existingBookIds, existingSettingKeys}`, or null with an older library.
  Map<String, dynamic>? libraryRestorePlan(Map<String, dynamic> request) {
    final call = _libraryRestorePlan;
    return call == null
        ? null
        : _callJson(call, request, 'library restore plan');
  }

  /// The response of `converter_chapter_duration_estimates_json_v1` for
  /// `{chapters: [{index?, text?, chars?, textOffset?}]}`, or null when the
  /// loaded library predates this symbol.
  Map<String, dynamic>? chapterDurationEstimates(Map<String, dynamic> request) {
    final call = _chapterDurationEstimates;
    if (call == null) return null;
    return _callJson(call, request, 'chapter duration estimates request');
  }

  /// The response of `converter_chapter_range_json_v1` for
  /// `{chapters: [{index?, name?, level?}], text?, from?, to?, all?}`, or null
  /// when the loaded library predates this symbol.
  Map<String, dynamic>? chapterRange(Map<String, dynamic> request) {
    final call = _chapterRange;
    if (call == null) return null;
    return _callJson(call, request, 'chapter range request');
  }

  /// Whole-book percentage, or null for an invalid position or an older library.
  int? libraryReadingProgressPercent(
    int index,
    int total,
    int offset,
    int length,
  ) {
    final percent = _readingProgress?.call(index, total, offset, length);
    return percent == -1 ? null : percent;
  }

  /// The response of `converter_playback_resume_rewind_json_v1` for one resume
  /// `{pausedAtMs?, nowMs, positionSeconds, shortRewindSeconds?, longRewindSeconds?}`:
  /// `{pause, rewindSeconds, positionSeconds}`. Null with an older library.
  Map<String, dynamic>? playbackResumeRewind(Map<String, dynamic> request) {
    final call = _resumeRewind;
    return call == null
        ? null
        : _callJson(call, request, 'resume rewind request');
  }

  /// The rewind choices, defaults and pause thresholds:
  /// `{options, shortRewindSeconds, longRewindSeconds, shortPauseSeconds, longPauseSeconds}`.
  /// Null with an older library.
  Map<String, dynamic>? playbackResumeRewindOptions() {
    final call = _resumeRewindOptions;
    final json = call == null ? null : _take(call());
    return json == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(json) as Map);
  }

  /// converter-core's `reading_position::decide_save`: whether the reading position may replace
  /// the saved one. Request `{restoreResolved, candidate:{chapterIndex}, chapterCount?}`,
  /// response `{write, reason}`. Null with an older library.
  Map<String, dynamic>? readingPositionDecideSave(
    Map<String, dynamic> request,
  ) {
    final call = _readingSaveDecision;
    return call == null
        ? null
        : _callJson(call, request, 'reading position save request');
  }

  /// converter-core's `reading_position::restore_target`: the chapter a saved reading position
  /// opens. Request `{savedChapterIndex, chapterCount}`, response `{chapterIndex, exact}`.
  /// Null for a book without chapters or with an older library.
  Map<String, dynamic>? readingPositionRestoreTarget(
    Map<String, dynamic> request,
  ) {
    final call = _readingRestoreTarget;
    return call == null
        ? null
        : _callJson(call, request, 'reading position restore request');
  }

  /// converter-core's `reading_position::opening_target`: the chapter a book opens at. Request
  /// `{savedChapterIndex?, currentChapterIndex?, chapterChars:[int]}`, response
  /// `{chapterIndex, exact}`; null for a book without chapters or with an older library.
  Map<String, dynamic>? readingPositionOpeningTarget(
    Map<String, dynamic> request,
  ) {
    final call = _readingOpeningTarget;
    return call == null
        ? null
        : _callJson(call, request, 'reading position opening request');
  }

  /// converter-core's `playback_resume::restore_target`: where a rebuilt playback queue opens.
  /// Request `{saved?:{chapterIndex, positionSeconds, textOffset?, estimated?},
  /// readerChapterIndex?, queue:[{chapterIndex, textOffset?}]}`, response
  /// `{queueIndex, positionSeconds, exact}`. Null when the queue must not be loaded (empty, or
  /// without the chapter that was heard) or with an older library.
  Map<String, dynamic>? playbackResumeRestoreTarget(
    Map<String, dynamic> request,
  ) {
    final call = _playbackRestoreTarget;
    if (call == null) return null;
    final text = jsonEncode(request).toNativeUtf8();
    try {
      final json = _take(call(text));
      if (json == null) {
        throw StateError(
          'converter-core rejected the playback restore request',
        );
      }
      final decoded = jsonDecode(json);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } finally {
      malloc.free(text);
    }
  }

  /// converter-core's decision whether a reopened book starts playing by itself
  /// (`{action: start|wait|skip, reason}`). Null with an older library.
  Map<String, dynamic>? playbackAutoStart(Map<String, dynamic> request) {
    final call = _autoStart;
    return call == null ? null : _callJson(call, request, 'auto start request');
  }

  /// converter-core's smallest contents entry being narrated, with its own time range
  /// (NOW-PLAYING-LEAF-CHAPTER-20261214). Request `{toc, anchors, chapterIndex (1-based),
  /// chapterTextLength, audioStartOffset?, positionSeconds, durationSeconds}`, response
  /// `{title, number, startSeconds, endSeconds, durationSeconds, elapsedSeconds}`. Null when the
  /// book has no contents list or with an older library.
  Map<String, dynamic>? nowPlayingLeaf(Map<String, dynamic> request) {
    final call = _nowPlayingLeaf;
    if (call == null) return null;
    final text = jsonEncode(request).toNativeUtf8();
    try {
      final json = _take(call(text));
      if (json == null) {
        throw StateError(
          'converter-core rejected the now playing leaf request',
        );
      }
      final decoded = jsonDecode(json);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } finally {
      malloc.free(text);
    }
  }

  /// converter-core's answer whether a book is the one the player holds
  /// (`{isPlaying}`, PLAYING-BOOK-IDENTITY-IN-CORE-20261214). Null with an older library.
  Map<String, dynamic>? playingBook(Map<String, dynamic> request) {
    final call = _playingBook;
    return call == null
        ? null
        : _callJson(call, request, 'playing book request');
  }

  /// `{hold}`: whether the reader must keep the screen awake. Null with an older library.
  Map<String, dynamic>? keepScreenOn(Map<String, dynamic> request) {
    final call = _keepScreenOn;
    return call == null
        ? null
        : _callJson(call, request, 'keep screen on request');
  }

  /// `{defaultEnabled}` of "Keep screen on". Null with an older library.
  Map<String, dynamic>? keepScreenOnOptions() {
    final call = _keepScreenOnOptions;
    final json = call == null ? null : _take(call());
    return json == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(json) as Map);
  }

  /// Opens the bounded on-device log (DEVICE-LOGS-BOUNDED-20261214) in [directory]. False
  /// with an older library or when the core cannot open it.
  bool deviceLogOpen(String directory, String client) {
    final call = _logOpen;
    if (call == null) return false;
    final dir = directory.toNativeUtf8();
    final who = client.toNativeUtf8();
    try {
      return call(dir, who) == 0;
    } finally {
      malloc.free(dir);
      malloc.free(who);
    }
  }

  /// Appends one event to the on-device log; the core redacts text, secrets and paths.
  bool deviceLogAppend(
    String component,
    String event,
    Map<String, Object?> fields,
  ) {
    final call = _logAppend;
    if (call == null) return false;
    final c = component.toNativeUtf8();
    final e = event.toNativeUtf8();
    final f = jsonEncode(fields).toNativeUtf8();
    try {
      return call(c, e, f) == 0;
    } finally {
      malloc.free(c);
      malloc.free(e);
      malloc.free(f);
    }
  }

  bool deviceLogFlush() => _logFlush?.call() == 0;

  /// `{defaultEnabled}` of "Resume playback when the app opens". Null with an older library.
  Map<String, dynamic>? playbackAutoStartOptions() {
    final call = _autoStartOptions;
    final json = call == null ? null : _take(call());
    return json == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(json) as Map);
  }

  /// converter-core's `sentence_spans::sentence_timing` for one chapter: request
  /// `{chapterIndex, text, textOffset?, durationSeconds?, wpm?, segments?}`, response
  /// `{source, spans:[{id, text, startChar, endChar}], timing:[{id, startMs, endMs, sentenceId}]}`
  /// with offsets in Unicode scalars of `text`. Null with an older library.
  Map<String, dynamic>? sentenceTiming(Map<String, dynamic> request) {
    final call = _sentenceTiming;
    return call == null
        ? null
        : _callJson(call, request, 'sentence timing request');
  }

  /// converter-core's `playback_clock::clock_seconds`: real seconds to hear [audioSeconds] at
  /// [speed]; without the library the audio seconds stand for themselves.
  double playbackClockSeconds(double audioSeconds, double speed) =>
      _playbackClock?.call(audioSeconds, speed) ?? audioSeconds;

  /// converter-core's `narration_pairing::follow_target`: the page to turn to so the reader
  /// shows the narrated page, or null to stay (also with an older library).
  int? followTargetPage({
    required bool suspended,
    required int shown,
    required int? narrated,
    required bool follow,
  }) {
    final page = _followTarget?.call(suspended, shown, narrated ?? -1, follow);
    return page == null || page < 0 ? null : page;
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
