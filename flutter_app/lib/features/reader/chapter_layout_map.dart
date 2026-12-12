import 'dart:math';

import '../../models/ebook_fulltext.dart';

/// A position as list position of the chapter and Unicode scalar offset in it.
typedef ChapterPosition = ({int chapter, int offset});

/// A highlighted or corrected range inside one chapter.
typedef ChapterRange = ({int chapter, int start, int end});

typedef _Part = ({int chapter, int base, int length});

/// Translates positions saved while untitled files were folded into the chapter
/// before them to the layout that keeps one chapter per file.
class ChapterLayoutMap {
  ChapterLayoutMap._(this._parts);

  /// For each folded chapter, the per-file chapters it was made of.
  final List<List<_Part>> _parts;

  /// Null when [perFile] is not an exact split of [folded]; saved data must then
  /// stay as it is.
  static ChapterLayoutMap? between(
    List<FulltextChapter> folded,
    List<FulltextChapter> perFile,
  ) {
    final all = <List<_Part>>[];
    var next = 0;
    for (final whole in folded) {
      final parts = <_Part>[];
      final joined = StringBuffer();
      var base = 0;
      do {
        if (next == perFile.length) return null;
        final text = perFile[next].text;
        // The parser joins a folded file to its chapter with one space.
        if (parts.isNotEmpty) joined.write(' ');
        joined.write(text);
        final length = text.runes.length;
        parts.add((chapter: next++, base: base, length: length));
        base += length + 1;
      } while (joined.length < whole.text.length);
      if (joined.toString() != whole.text) return null;
      all.add(parts);
    }
    return next == perFile.length && all.isNotEmpty
        ? ChapterLayoutMap._(all)
        : null;
  }

  /// The per-file chapters of a folded chapter; one when it was not split.
  List<int> filesOf(int chapter) => chapter < 0 || chapter >= _parts.length
      ? const []
      : [for (final part in _parts[chapter]) part.chapter];

  ChapterPosition locate(int chapter, int offset) {
    if (chapter >= _parts.length) {
      final last = _parts.last.last;
      return (chapter: last.chapter, offset: last.length);
    }
    final parts = _parts[max(chapter, 0)];
    final part = parts.lastWhere(
      (part) => part.base <= offset,
      orElse: () => parts.first,
    );
    return (
      chapter: part.chapter,
      offset: (offset - part.base).clamp(0, part.length),
    );
  }

  /// One range per file the original range touches.
  List<ChapterRange> locateRange(int chapter, int start, int end) {
    if (chapter < 0 || chapter >= _parts.length) return const [];
    return [
      for (final part in _parts[chapter])
        if (start < part.base + part.length && end > part.base)
          (
            chapter: part.chapter,
            start: max(start - part.base, 0),
            end: min(end - part.base, part.length),
          ),
    ];
  }
}
