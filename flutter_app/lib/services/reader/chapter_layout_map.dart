import '../../models/ebook_fulltext.dart';

/// A position as list position of the chapter and Unicode scalar offset in it.
typedef ChapterPosition = ({int chapter, int offset});

/// A highlighted or corrected range inside one chapter.
typedef ChapterRange = ({int chapter, int start, int end});

/// Translates positions saved while untitled files were folded into the chapter
/// before them to the layout that keeps one chapter per file.
class ChapterLayoutMap {
  /// Null when [perFile] is not an exact split of [folded]; saved data must then
  /// stay as it is.
  static ChapterLayoutMap? between(
    List<FulltextChapter> folded,
    List<FulltextChapter> perFile,
  ) => null;

  ChapterPosition locate(int chapter, int offset) => throw UnimplementedError();

  List<ChapterRange> locateRange(int chapter, int start, int end) =>
      throw UnimplementedError();
}
