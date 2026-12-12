import 'package:flutter/foundation.dart' show debugPrint;

import '../../models/job_snapshot.dart';
import '../conversion/converter_core_json.dart';
import '../../features/reader/chapter_index_mapper.dart';

/// Routes resume-position saves and restores between the
/// `AudioPlayerService` player axis and the EPUB chapter axis stored
/// in `ResumeStore`.
///
/// Without this, `book_open_screen` was saving a player_index dressed
/// as a chapter index and restoring it by matching `c.index` directly
/// — that round-trip only worked for linear books (no skipped /
/// pending chapters). For sparse layouts the saved value pointed to
/// nowhere and the user lost their listening position on app relaunch.
class ResumePositionRouter {
  ResumePositionRouter({required List<ChapterProgress> playableChapters})
      : _playableChapters = playableChapters,
        _mapper = ChapterIndexMapper(playableChapters);

  final List<ChapterProgress> _playableChapters;
  final ChapterIndexMapper _mapper;

  /// Translates the *current* player index (an index into the queue
  /// passed to `setQueue`) into the EPUB-axis value we want to persist
  /// in `ResumeStore`. Returns null when the player index is out of
  /// range — caller should skip the save in that case.
  int? saveValueForPlayerIndex(int playerIndex) =>
      _mapper.epubIndexForPlayableIndex(playerIndex);

  /// Where the rebuilt queue opens, from converter-core's `playback_resume::restore_target`, as
  /// on the iPhone. Null when the queue must not be loaded: the library cannot answer, the queue
  /// is empty, or it lacks the chapter that was heard.
  ResumeTarget? restoreTarget({
    ({int chapter, double seconds})? saved,
    int? savedTextOffset,
    int? readerChapterIndex,
    ConverterCoreJson? core,
  }) {
    final engine = core ?? (ConverterCoreJson.available ? ConverterCoreJson.shared : null);
    if (engine == null) return null;
    final queue = [
      for (final chapter in _playableChapters)
        if (chapter.downloadUrl != null)
          (chapterIndex: chapter.index, textOffset: chapter.textOffset ?? 0),
    ];
    try {
      final reply = engine.playbackResumeRestoreTarget({
        if (saved != null)
          'saved': {
            'chapterIndex': saved.chapter,
            'positionSeconds': saved.seconds.isFinite ? saved.seconds : 0.0,
            // A save from before the offset was recorded matches the queued start.
            'textOffset':
                savedTextOffset ??
                queue
                    .where((queued) => queued.chapterIndex == saved.chapter)
                    .map((queued) => queued.textOffset)
                    .firstOrNull ??
                0,
            'estimated': !saved.seconds.isFinite,
          },
        'readerChapterIndex': ?readerChapterIndex,
        'queue': [
          for (final queued in queue)
            {'chapterIndex': queued.chapterIndex, 'textOffset': queued.textOffset},
        ],
      });
      if (reply == null) return null;
      return ResumeTarget(
        queueIndex: (reply['queueIndex'] as num).toInt(),
        positionSeconds: (reply['positionSeconds'] as num).toDouble(),
        exact: reply['exact'] == true,
      );
    } on Object catch (error) {
      debugPrint('Playback restore target unavailable: $error');
      return null;
    }
  }
}

/// Where a rebuilt playback queue opens, paused.
class ResumeTarget {
  const ResumeTarget({
    required this.queueIndex,
    required this.positionSeconds,
    required this.exact,
  });

  final int queueIndex;
  final double positionSeconds;

  /// True when [positionSeconds] is the saved time, measured on this queue's own audio.
  final bool exact;
}
