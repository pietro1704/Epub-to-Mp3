import 'dart:async';

import '../../models/ebook_fulltext.dart';
import '../../services/conversion/converter_core_json.dart';

/// Maps a chapter audio position (seconds) to a sentence id.
///
/// The sentence spans and their timing table come from converter-core
/// (`sentence_spans::sentence_timing`), shared with iOS/macOS: the backend
/// `segments[]` when every segment is timed, otherwise an estimate that spreads
/// the chapter duration (or [wpm] when it is unknown) over the sentences.
class TimingEntry {
  const TimingEntry({
    required this.id,
    required this.startMs,
    required this.endMs,
    String? sentenceId,
  }) : sentenceId = sentenceId ?? id;
  final String id;
  final int startMs;
  final int endMs;

  /// The sentence span the reader highlights for this entry.
  final String sentenceId;
}

enum TimingSource { segments, wpmEstimate, empty }

class SyncEngine {
  SyncEngine({this.wpm = 200, this.core});

  /// Narration speed for a chapter whose duration is unknown; converter-core
  /// raises it to its minimum.
  final int wpm;

  /// The converter library; [ConverterCoreJson.shared] when null.
  final ConverterCoreJson? core;

  List<SentenceSpan> spans = const [];
  List<TimingEntry> timing = const [];
  TimingSource source = TimingSource.empty;
  String? currentSentenceId;

  final _controller = StreamController<String?>.broadcast();
  Stream<String?> get currentSentence => _controller.stream;

  void dispose() => _controller.close();

  /// [textOffset] is where the audio starts in the chapter text (Unicode
  /// scalars): audio of a listening started inside the chapter covers only the
  /// sentences from there on.
  void load(
    FulltextChapter chapter,
    double chapterDurationSeconds, {
    int textOffset = 0,
  }) {
    final response = (core ?? ConverterCoreJson.sharedIfAvailable)?.sentenceTiming({
      'chapterIndex': chapter.index,
      'text': chapter.text,
      'textOffset': textOffset,
      'durationSeconds': chapterDurationSeconds.isFinite ? chapterDurationSeconds : 0,
      'wpm': wpm,
      'segments': [
        for (final segment in chapter.segments ?? const <FulltextSegment>[])
          {
            if (segment.id != null) 'id': segment.id,
            'text': segment.text,
            if (segment.startMs != null) 'startMs': segment.startMs,
            if (segment.endMs != null) 'endMs': segment.endMs,
          },
      ],
    });
    spans = List.unmodifiable(sentenceSpansFromJson(response?['spans']));
    timing = List.unmodifiable([
      for (final entry in (response?['timing'] as List? ?? const []).cast<Map>())
        TimingEntry(
          id: entry['id'] as String,
          startMs: entry['startMs'] as int,
          endMs: entry['endMs'] as int,
          sentenceId: entry['sentenceId'] as String,
        ),
    ]);
    source = switch (response?['source']) {
      'segments' => TimingSource.segments,
      'wpmEstimate' => TimingSource.wpmEstimate,
      _ => TimingSource.empty,
    };
    _emit(null);
  }

  String? update(double positionSeconds) {
    if (timing.isEmpty) {
      _emit(null);
      return null;
    }
    final positionMs = (positionSeconds * 1000.0).round();
    TimingEntry? active;
    for (final e in timing) {
      if (positionMs >= e.startMs && positionMs < e.endMs) {
        active = e;
        break;
      }
    }
    if (active == null) {
      // Fallback: latest entry whose start is <= position.
      for (final e in timing) {
        if (positionMs >= e.startMs) active = e;
      }
    }
    final last = timing.last;
    if (positionMs >= last.endMs) {
      _emit(null);
      return null;
    }
    final id = active?.sentenceId;
    _emit(id);
    return id;
  }

  void _emit(String? id) {
    if (id == currentSentenceId) return;
    currentSentenceId = id;
    if (!_controller.isClosed) _controller.add(id);
  }
}
