import 'package:flutter/foundation.dart';

import '../conversion/converter_core_json.dart';

/// The chapter the reader opens (card READING-POSITION-LOST-ON-RETURN, SHARED-A1).
///
/// [savedChapter] is where the reading stopped (null when nothing was saved; a saved 0 counts) and
/// [initialChapterIndex] the chapter of the listening resume. The choice is converter-core's
/// `reading_position::opening_target`, the same rule the Apple clients use: the saved place wins,
/// then the chapter already held, then the first chapter of at least 1000 characters.
/// [chapterChars] is the text length of each chapter in reading order.
int readerOpeningChapter({
  required int? savedChapter,
  required int initialChapterIndex,
  required List<int> chapterChars,
}) {
  if (chapterChars.isEmpty) return 0;
  try {
    final target = ConverterCoreJson.shared.readingPositionOpeningTarget({
      'savedChapterIndex': ?savedChapter,
      'currentChapterIndex': initialChapterIndex,
      'chapterChars': chapterChars,
    });
    final chapter = target?['chapterIndex'];
    if (chapter is int) return chapter;
  } on Object catch (error) {
    debugPrint('Reading position opening unavailable: $error');
  }
  // No rule available (older library): stay inside the book, no local reading heuristic.
  final wanted = savedChapter ?? initialChapterIndex;
  return wanted.clamp(0, chapterChars.length - 1).toInt();
}
