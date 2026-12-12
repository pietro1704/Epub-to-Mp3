import 'dart:convert';

import 'package:flutter_app/models/book_language_corrections.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/storage/bookmark_store.dart';
import 'package:flutter_app/features/library/storage/chapter_layout_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Structural indices differ from list positions, as with a real TOC.
const folded = [
  FulltextChapter(index: 1, text: 'Cover'),
  FulltextChapter(index: 2, text: 'One 🎧 two three'),
  FulltextChapter(index: 3, text: 'End'),
];
const perFile = [
  FulltextChapter(index: 1, text: 'Cover'),
  FulltextChapter(index: 2, text: 'One 🎧'),
  FulltextChapter(index: 4, text: 'two'),
  FulltextChapter(index: 5, text: 'three'),
  FulltextChapter(index: 3, text: 'End'),
];

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'readPos_ch_book': 1,
      'readPos_sourceChapter_book': 1,
      'readPos_offset_book': 12,
      'readPos_ch_other': 1,
    });
    prefs = await SharedPreferences.getInstance();
    final bookmarks = BookmarkStore(prefs: prefs);
    // A plain bookmark: list position and scalar offset.
    bookmarks.addBookmark(
      bookId: 'book',
      chapterIndex: 2,
      chapterTitle: 'End',
      startChar: 1,
    );
    // A highlight: chapter index and UTF-16 offsets (the emoji takes two).
    bookmarks.addBookmark(
      bookId: 'book',
      chapterIndex: 2,
      chapterTitle: 'One',
      startChar: 7,
      endChar: 13,
      selectedText: 'two th',
      note: 'mine',
    );
    bookmarks.addBookmark(bookId: 'other', chapterIndex: 2, chapterTitle: 'x');
    await BookLanguageCorrections(prefs).set(
      'en',
      bookId: 'book',
      passage: const PassageLanguageCorrection(
        chapterIndex: 1,
        start: 6,
        end: 9,
        language: '',
      ),
    );
  });

  Future<bool> migrate() =>
      ChapterLayoutMigration(prefs)
          .run('book', folded: folded, perFile: perFile);

  List<(int, int, int, String, String?)> marks(String book) => [
    for (final b in BookmarkStore(prefs: prefs).bookmarks)
      if (b.bookId == book)
        (b.chapterIndex, b.startChar, b.endChar, b.selectedText, b.note),
  ];

  void expectMigrated() {
    expect(prefs.getInt('readPos_ch_book'), 3);
    expect(prefs.getInt('readPos_sourceChapter_book'), 3);
    expect(prefs.getInt('readPos_offset_book'), 2);
    expect(prefs.getInt('readPos_ch_other'), 1);
    expect(
      marks('book'),
      unorderedEquals([
        (4, 1, 0, '', null),
        (4, 0, 3, 'two', 'mine'),
        (5, 0, 2, 'th', 'mine'),
      ]),
    );
    expect(marks('other'), [(2, 0, 0, '', null)]);
    final passage = BookLanguageCorrections(prefs).decision('book').passages;
    expect(
      [for (final p in passage) (p.chapterIndex, p.start, p.end, p.language)],
      [(2, 0, 3, 'en')],
    );
    expect(
      BookmarkStore(prefs: prefs).bookmarks.map((b) => b.id).toSet(),
      hasLength(4),
    );
  }

  test(
    'reading position, bookmarks, highlights and corrections move',
    () async {
      expect(await migrate(), isTrue);

      expectMigrated();
    },
  );

  test('the original values stay in a backup', () async {
    final before = prefs.getString('bookmarks.v1')!;

    await migrate();

    final backup = jsonDecode(
      prefs.getString(ChapterLayoutMigration.backupKey('book'))!,
    ) as Map<String, dynamic>;
    expect(backup['readPos_offset'], 12);
    expect(
      backup['bookmarks'],
      (jsonDecode(before) as List).where((b) => b['bookId'] == 'book').toList(),
    );
  });

  test('running again or after an interruption never moves twice', () async {
    await migrate();
    await migrate();
    expectMigrated();

    await prefs.remove(ChapterLayoutMigration.doneKey('book'));
    await migrate();
    expectMigrated();
  });

  test('a layout that does not match changes nothing', () async {
    final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};

    expect(
      await ChapterLayoutMigration(prefs)
          .run('book', folded: folded, perFile: folded.sublist(1)),
      isFalse,
    );

    expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
  });
}
