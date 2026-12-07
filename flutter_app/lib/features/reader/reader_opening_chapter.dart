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
  if (savedChapter != null && initialChapterIndex == 0) {
    return savedChapter > 0 ? savedChapter : firstReadable;
  }
  return initialChapterIndex == 0 ? firstReadable : initialChapterIndex;
}
