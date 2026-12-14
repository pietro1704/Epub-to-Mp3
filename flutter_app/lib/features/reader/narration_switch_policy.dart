import 'dart:convert';
import 'dart:ui' show TextRange;

import '../../models/ebook_fulltext.dart';
import '../../models/job_snapshot.dart';
import '../../models/reader_listening_position.dart';
import '../../models/tts_preferences.dart';
import '../conversion/converter_core_json.dart';
import '../playback/chapter_duration_estimate.dart';

/// Whether a Settings change alters how the book is narrated (voice, language voices, silence
/// trim, punctuation, footnotes, fallback). While listening, the audio still to come is then made
/// again with it; a change that leaves the narration as it is does nothing.
bool narrationSettingsChanged(TtsPreferences before, TtsPreferences after) =>
    jsonEncode(before.toJson()) != jsonEncode(after.toJson());

/// Where a new listening job starts after the narration model changes, or
/// `null` when nothing is playing: the choice is then only saved and the next
/// listen captures it.
///
/// The sentence being read wins; otherwise audio that is already playing wins over the reader's visible page, which
/// can still show an earlier chapter. Inside the playing chapter the reader's
/// offset is kept because the reader follows playback.
ReaderListeningPosition? narrationSwitchRestartPosition({
  ReaderListeningPosition? sentence,
  required ReaderListeningPosition? position,
  required int? playingChapter,
  required bool listening,
  required bool supportsPositionedStart,
}) {
  if (!listening || !supportsPositionedStart) return null;
  // The sentence being read is the exact point to resume from.
  if (sentence != null) return sentence;
  if (playingChapter == null) return position;
  if (position != null && position.chapterIndex == playingChapter) {
    return position;
  }
  return ReaderListeningPosition(playingChapter, 0);
}

/// Exact source position of the sentence being spoken in [chapter]: the
/// measured speech range when alignment exists, otherwise the live sentence.
/// Returns null when neither is known or does not fit the chapter text.
/// [position] is the chapter's place in the book (the axis of the audio queue
/// and of listening starts), not the parser's `FulltextChapter.index`.
ReaderListeningPosition? liveSentenceStart({
  required FulltextChapter chapter,
  required int position,
  required TextRange? measured,
  required String? liveSentenceId,
}) {
  try {
    if (measured != null) {
      // The measured range is the spoken word; resume at its sentence start.
      final word = ReaderListeningPosition.fromUtf16(
        position,
        chapter.text,
        measured.start,
      );
      var start = word;
      for (final span in chapter.splitSentences()) {
        final candidate = ReaderListeningPosition.fromSourceScalar(
          position,
          chapter.text,
          span.startChar,
        );
        if (candidate.textOffset > word.textOffset) break;
        start = candidate;
      }
      return start;
    }
    final span = chapter
        .splitSentences()
        .where((candidate) => candidate.id == liveSentenceId)
        .firstOrNull;
    if (span == null) return null;
    return ReaderListeningPosition.fromSourceScalar(
      position,
      chapter.text,
      span.startChar,
    );
  } on FormatException {
    return null;
  }
}

/// The id of the last sentence of [chapter] starting at or before the source scalar [offset].
String? sentenceIdAtSourceOffset(
  FulltextChapter chapter,
  List<SentenceSpan> spans,
  int offset,
) {
  // Spans start in reading order: the last one starting at or before [offset] is found by
  // bisection, and the chapter is measured once, not once per span per position tick.
  var low = 0, high = spans.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (spans[middle].startChar <= offset) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  if (low == 0) return null;
  final found = spans[low - 1];
  if (found.startChar < 0 || found.startChar >= _scalarCount(chapter.text)) {
    return null;
  }
  return found.id;
}

String? _measuredText;
int _measuredScalars = 0;

int _scalarCount(String text) {
  if (!identical(text, _measuredText)) {
    _measuredScalars = text.runes.length;
    _measuredText = text;
  }
  return _measuredScalars;
}

/// Last resort when the audio carries no alignment and no live sentence is
/// known: the sentence that sits at the same fraction of the chapter text as
/// [seconds] sits in the chapter audio. Returns null for unknown durations.
ReaderListeningPosition? estimatedSentenceStart({
  required FulltextChapter chapter,
  required int position,
  required double seconds,
  required double durationSeconds,
  int textOffset = 0,
}) {
  if (!seconds.isFinite ||
      !durationSeconds.isFinite ||
      seconds < 0 ||
      durationSeconds <= 0) {
    return null;
  }
  final spans = chapter.splitSentences();
  if (spans.isEmpty) return null;
  final total = spans.last.endChar;
  final from = textOffset.clamp(0, total);
  final target =
      from +
      ((total - from) * (seconds / durationSeconds).clamp(0.0, 0.999)).floor();
  var chosen = spans.first;
  for (final span in spans) {
    if (span.startChar > target) break;
    chosen = span;
  }
  try {
    return ReaderListeningPosition.fromSourceScalar(
      position,
      chapter.text,
      chosen.startChar,
    );
  } on FormatException {
    return null;
  }
}

/// Where synthesis restarts when a skip lands outside the audio that already
/// exists (a chapter that is still being synthesized cannot be sought).
///
/// [startSourceOffset] is where this chapter's audio started, in source
/// scalars (0 for a job that began at the chapter start); [targetSeconds] is the
/// requested media time inside that audio. The text position is estimated from
/// `converter-core`'s chapter duration estimate (or an explicit
/// [scalarsPerSecond]) and snapped to a sentence start. Returns null when the
/// target falls beyond the chapter text: the skip then continues into the next
/// chapter.
ReaderListeningPosition? skipRestartPosition({
  required FulltextChapter chapter,
  required int position,
  required int startSourceOffset,
  required double targetSeconds,
  double? scalarsPerSecond,
  ConverterCoreJson? core,
}) {
  if (!targetSeconds.isFinite) return null;
  final spans = chapter.splitSentences();
  if (spans.isEmpty) return null;
  final startDisplay = startSourceOffset;
  final int target;
  if (scalarsPerSecond != null) {
    if (scalarsPerSecond <= 0) return null;
    target = (startDisplay + scalarsPerSecond * targetSeconds).floor();
  } else {
    final estimatedSeconds = estimateChapterDurationSeconds(
      text: chapter.text,
      textOffset: startSourceOffset,
      core: core,
    );
    if (estimatedSeconds <= 0) return null;
    final remaining = spans.last.endChar - startDisplay;
    if (remaining <= 0) return null;
    target = (startDisplay + remaining * (targetSeconds / estimatedSeconds))
        .floor();
  }
  if (target >= spans.last.endChar) return null;
  var chosen = spans.first;
  for (final span in spans) {
    if (span.startChar > target) break;
    chosen = span;
  }
  try {
    return ReaderListeningPosition.fromSourceScalar(
      position,
      chapter.text,
      chosen.startChar,
    );
  } on FormatException {
    return null;
  }
}

/// [estimatedSentenceStart] for the queued chapter [audio]. Its audio narrates the
/// text from [ChapterProgress.textOffset] on. While it is still being synthesized
/// the player measures nothing, or only the part produced so far, so the length
/// comes from `converter-core`'s pre-synthesis estimate.
ReaderListeningPosition? queuedAudioSentenceStart({
  required FulltextChapter chapter,
  required int position,
  required ChapterProgress audio,
  required double seconds,
  required double durationSeconds,
  int? anchoredOffset,
  ConverterCoreJson? core,
}) {
  if (anchoredOffset != null) {
    return ReaderListeningPosition(position, anchoredOffset);
  }
  final textOffset = audio.textOffset ?? 0;
  var duration = durationSeconds;
  if (audio.status == 'running' || duration <= 0) {
    final recorded = audio.durationSeconds ?? 0;
    final estimate = recorded.isFinite && recorded > 0
        ? recorded
        : estimateChapterDurationSeconds(
            text: chapter.text,
            chars: audio.chars,
            textOffset: textOffset,
            core: core,
          );
    if (estimate > duration) duration = estimate;
  }
  return estimatedSentenceStart(
    chapter: chapter,
    position: position,
    seconds: seconds,
    durationSeconds: duration,
    textOffset: textOffset,
  );
}
