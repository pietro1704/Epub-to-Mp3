import 'package:flutter/foundation.dart';

import '../../services/conversion/converter_core_json.dart';

/// The chapter the reader opens (card READING-POSITION-LOST-ON-RETURN).
///
/// [savedChapter] is where the reading stopped (0 when nothing was saved) and
/// [initialChapterIndex] the chapter of the listening resume, which a caller
/// passes whenever the book has audio. Where the reading stopped is the place
/// the user returns to; the listening position only decides a book that was
/// never read.
int readerOpeningChapter({
  required int? savedChapter,
  required int initialChapterIndex,
  required int firstReadable,
  required int chapterCount,
}) {
  final last = chapterCount > 0 ? chapterCount - 1 : 0;
  if (savedChapter != null && savedChapter > 0) {
    // A reparse with fewer chapters opens the last one, never the first: converter-core's
    // `reading_position::restore_target`, as on the iPhone.
    try {
      final target = ConverterCoreJson.shared.readingPositionRestoreTarget({
        'savedChapterIndex': savedChapter,
        'chapterCount': chapterCount,
      });
      final chapter = target?['chapterIndex'];
      if (chapter is int) return chapter;
    } on Object catch (error) {
      debugPrint('Reading position restore unavailable: $error');
    }
    return savedChapter > last ? last : savedChapter;
  }
  return initialChapterIndex == 0 ? firstReadable : initialChapterIndex;
}
