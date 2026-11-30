import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/services/reader/chapter_layout_map.dart';
import 'package:flutter_test/flutter_test.dart';

List<FulltextChapter> chapters(List<String> texts) => [
  for (final (index, text) in texts.indexed)
    FulltextChapter(index: index, text: text),
];

void main() {
  // The Rust parser joins a folded file to its chapter with one space.
  // The emoji proves offsets count Unicode scalars, not UTF-16 units.
  final folded = chapters(['Cover', 'One 🎧 two three', 'End']);
  final perFile = chapters(['Cover', 'One 🎧', 'two', 'three', 'End']);

  test('a saved position moves to the file that holds it', () {
    final map = ChapterLayoutMap.between(folded, perFile)!;

    expect(map.locate(0, 3), (chapter: 0, offset: 3));
    expect(map.locate(1, 4), (chapter: 1, offset: 4));
    expect(map.locate(1, 6), (chapter: 2, offset: 0));
    expect(map.locate(1, 12), (chapter: 3, offset: 2));
    expect(map.locate(2, 1), (chapter: 4, offset: 1));
  });

  test('the joining space belongs to the end of the file before it', () {
    final map = ChapterLayoutMap.between(folded, perFile)!;

    expect(map.locate(1, 5), (chapter: 1, offset: 5));
  });

  test('offsets outside a chapter stay inside the book', () {
    final map = ChapterLayoutMap.between(folded, perFile)!;

    expect(map.locate(1, -1), (chapter: 1, offset: 0));
    expect(map.locate(1, 999), (chapter: 3, offset: 5));
    expect(map.locate(99, 0), (chapter: 4, offset: 3));
  });

  test('a highlight across two files keeps every highlighted part', () {
    final map = ChapterLayoutMap.between(folded, perFile)!;

    expect(map.locateRange(1, 4, 12), [
      (chapter: 1, start: 4, end: 5),
      (chapter: 2, start: 0, end: 3),
      (chapter: 3, start: 0, end: 2),
    ]);
  });

  test('texts that are not an exact split are not mapped', () {
    expect(
      ChapterLayoutMap.between(folded, chapters(['Cover', 'End'])),
      isNull,
    );
    expect(
      ChapterLayoutMap.between(folded, [
        ...perFile,
        ...chapters(['extra']),
      ]),
      isNull,
    );
  });
}
