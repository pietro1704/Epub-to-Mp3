part of 'app_settings.dart';

extension ReadingPositionSettings on MirrorAppSettings {
  int savedChapterIndex(String bookId) =>
      _prefs.getInt('readPos_ch_$bookId') ?? 0;

  Future<void> saveChapterIndex(int index, String bookId) =>
      _prefs.setInt('readPos_ch_$bookId', index);

  int savedPageIndex(String bookId) => _prefs.getInt('readPos_pg_$bookId') ?? 0;

  Future<void> savePageIndex(int index, String bookId) =>
      _prefs.setInt('readPos_pg_$bookId', index);

  ({int chapter, int offset})? savedReadingPosition(String bookId) {
    final selectedChapter = _prefs.getInt('readPos_ch_$bookId');
    final sourceChapter = _prefs.getInt('readPos_sourceChapter_$bookId');
    final chapter = selectedChapter ?? sourceChapter;
    if (chapter == null) return null;
    return (chapter: chapter, offset: savedSourceOffset(bookId, chapter));
  }

  /// Offset in Unicode scalars, relative to the recorded source chapter.
  int savedSourceOffset(String? bookId, int chapter) =>
      bookId != null &&
          _prefs.getInt('readPos_sourceChapter_$bookId') == chapter
      ? _prefs.getInt('readPos_offset_$bookId') ?? 0
      : 0;

  /// The chapter and offset the source position was last recorded for, if any.
  ({int chapter, int offset})? recordedSourcePosition(String bookId) {
    final chapter = _prefs.getInt('readPos_sourceChapter_$bookId');
    return chapter == null
        ? null
        : (
            chapter: chapter,
            offset: _prefs.getInt('readPos_offset_$bookId') ?? 0,
          );
  }

  /// Writes only what changed: Android rewrites the whole preferences file per write.
  Future<void> saveSourceOffset(String bookId, int chapter, int offset) async {
    final recorded = recordedSourcePosition(bookId);
    await Future.wait([
      if (recorded?.chapter != chapter)
        _prefs.setInt('readPos_sourceChapter_$bookId', chapter),
      if (recorded?.offset != offset || recorded?.chapter != chapter)
        _prefs.setInt('readPos_offset_$bookId', offset),
    ]);
  }
}
