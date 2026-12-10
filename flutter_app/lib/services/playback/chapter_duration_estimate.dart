import '../../models/job_snapshot.dart';
import '../conversion/converter_core_json.dart';
import 'audio_player_interface.dart';

/// Estimates by character count already answered, per library: the formula only
/// depends on `(chars, textOffset)`, so a chapter whose inputs did not change
/// never crosses the JSON boundary twice.
final _charEstimates = Expando<Map<(int, int), double>>('charEstimates');

/// Pre-synthesis chapter duration estimate from `converter-core`.
///
/// Prefers [text] (200 wpm baseline shared with iOS/macOS) and falls back to
/// [chars] when only character count is available. Returns `0` when the
/// converter library is unavailable or the remaining span is empty.
double estimateChapterDurationSeconds({
  String? text,
  int? chars,
  int textOffset = 0,
  ConverterCoreJson? core,
}) {
  if (text == null && (chars == null || chars <= 0)) return 0;
  final engine = core ?? (ConverterCoreJson.available ? ConverterCoreJson.shared : null);
  if (engine == null) return 0;
  final cache = text == null
      ? (_charEstimates[engine] ??= <(int, int), double>{})
      : null;
  final key = (chars ?? 0, textOffset);
  final cached = cache?[key];
  if (cached != null) return cached;
  final entry = <String, Object>{
    'text': ?text,
    'chars': ?chars,
    if (textOffset > 0) 'textOffset': textOffset,
  };
  final response = engine.chapterDurationEstimates({'chapters': [entry]});
  final seconds = (response?['seconds'] as List?)?.firstOrNull;
  if (seconds is! num) return 0;
  final value = seconds.toDouble();
  final result = value.isFinite && value > 0 ? value : 0.0;
  cache?[key] = result;
  return result;
}

/// Active chapter duration shared by Now Playing, the in-app scrubber and
/// [PlaybackCoordinator]: measured audio length when known, or the
/// `converter-core` pre-synthesis estimate while queued or streaming.
double effectiveChapterDurationSeconds(
  AudioPlayerInterface player,
  ChapterProgress? chapter, {
  ConverterCoreJson? core,
}) {
  var seconds = player.durationSeconds;
  if (!seconds.isFinite || seconds < 0) seconds = 0;
  final recorded = chapter?.durationSeconds ?? 0;
  final estimate = recorded.isFinite && recorded > 0
      ? recorded
      : (chapter != null && (chapter.chars ?? 0) > 0
            ? estimateChapterDurationSeconds(
                chars: chapter.chars,
                textOffset: chapter.textOffset ?? 0,
                core: core,
              )
            : 0.0);
  if (chapter != null && chapter.status == 'running') {
    // The decoder only measures the part synthesized so far; keep the
    // converter-core estimate until the measured audio outgrows it.
    if (estimate > seconds) seconds = estimate;
  } else if (seconds <= 0) {
    seconds = estimate;
  }
  return seconds.isFinite && seconds > 0 ? seconds : 0;
}

/// Whether [effectiveChapterDurationSeconds] is currently showing an estimate
/// rather than a finalized measured duration.
bool isEffectiveChapterDurationEstimated(
  AudioPlayerInterface player,
  ChapterProgress? chapter,
) {
  if (chapter == null) return false;
  if (chapter.status == 'running') return true;
  final measured = player.durationSeconds;
  return (!measured.isFinite || measured <= 0) &&
      chapter.status != 'completed';
}
