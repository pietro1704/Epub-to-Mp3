import 'package:flutter/foundation.dart' show debugPrint;

import '../../features/playback/measured_speech_alignment.dart';
import '../conversion/converter_core_json.dart';

/// The narration timelines of the audio files a player holds. Each is read once, from the
/// leading tag of its file, for the queue item that plays it: an item that replaces another
/// never answers with the timeline of the file it replaced, and a timeline is dropped with
/// its item.
class FileNarrationTimelines {
  FileNarrationTimelines({Future<NarrationTimeline?> Function(Uri file)? read})
    : _read = read ?? _readTag;

  final Future<NarrationTimeline?> Function(Uri file) _read;
  final _items = Expando<_FileTimeline>();

  /// The chapter scalar offset that the [file] of queue [item] narrates at [position]. Null
  /// while its tag is being read and for audio that does not say; [duration] is the length of
  /// the file when the player knows it.
  int? sourceOffsetAt(
    Object item,
    Uri file,
    Duration position,
    Duration? duration,
  ) {
    if (file.scheme != 'file') return null;
    var entry = _items[item];
    if (entry == null) {
      _items[item] = entry = _FileTimeline();
      _load(entry, file);
    }
    return entry.timeline?.sourceOffsetAt(
      position.inMicroseconds / Duration.microsecondsPerSecond,
      fileSeconds: duration == null
          ? null
          : duration.inMicroseconds / Duration.microsecondsPerSecond,
    );
  }

  /// Without its timeline a file still plays; only the text position falls back to an estimate.
  Future<void> _load(_FileTimeline entry, Uri file) async {
    try {
      entry.timeline = await _read(file);
    } catch (error) {
      debugPrint('Narration timeline unavailable: $error');
    }
  }

  static Future<NarrationTimeline?> _readTag(Uri file) async {
    final tag = await MeasuredSpeechAlignment.readTag(file);
    return tag == null ? null : ConverterCoreJson.shared.narrationTimeline(tag);
  }
}

class _FileTimeline {
  NarrationTimeline? timeline;
}
