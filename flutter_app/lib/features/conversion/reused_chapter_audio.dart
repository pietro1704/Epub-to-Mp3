import 'dart:io';

import '../playback/streamed_chunk_metadata.dart';
import 'converter_core_json.dart';

/// Where a finished chapter file lets a listener start at [requestedOffset] without synthesizing
/// the chapter again. The coverage rule (a file that starts at X covers any place from X on, a
/// growing file only the text already synthesized) is converter-core's `seekMs`.
/// Null keeps the current behavior: the file does not cover the place, the core or the audio
/// length is unavailable, or no sentence time is valid.
Duration? reusedChapterSeek({
  required Map<String, dynamic>? Function(Map<String, dynamic>)? sentenceTiming,
  required int chapterIndex,
  required String text,
  required int storedOffset,
  required int requestedOffset,
  required String audioPath,
}) {
  if (requestedOffset == storedOffset) return Duration.zero;
  if (sentenceTiming == null) return null;
  final file = File(audioPath);
  if (!file.existsSync()) return null;
  final metadata = StreamedChunkMetadata.parse(file.readAsBytesSync());
  if (metadata == null || metadata.durationSeconds <= 0) return null;
  final response = sentenceTiming({
    'chapterIndex': chapterIndex,
    'text': text,
    'textOffset': storedOffset,
    'durationSeconds': metadata.durationSeconds,
    'seekTextOffset': requestedOffset,
  });
  final ms = (response?['seekMs'] as num?)?.toInt();
  return ms == null ? null : Duration(milliseconds: ms);
}

/// The shared library's sentence timing, when it is loaded.
Map<String, dynamic>? Function(Map<String, dynamic>)? sharedSentenceTiming() =>
    ConverterCoreJson.sharedIfAvailable?.sentenceTiming;
