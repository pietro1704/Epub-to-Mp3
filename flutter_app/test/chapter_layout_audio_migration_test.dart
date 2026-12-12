import 'dart:convert';

import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/conversion/local_conversion_record.dart';
import 'package:flutter_app/features/library/storage/chapter_layout_migration.dart';
import 'package:flutter_app/features/library/storage/local_conversion_store.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const folded = [
  FulltextChapter(index: 1, text: 'Cover'),
  FulltextChapter(index: 2, text: 'One two three'),
  FulltextChapter(index: 3, text: 'End'),
];
const perFile = [
  FulltextChapter(index: 1, name: 'Cover', text: 'Cover'),
  FulltextChapter(index: 2, name: 'One', text: 'One'),
  FulltextChapter(index: 4, name: 'two', text: 'two'),
  FulltextChapter(index: 5, name: 'three', text: 'three'),
  FulltextChapter(index: 3, name: 'End', text: 'End'),
];

void main() {
  late SharedPreferences prefs;

  Future<void> seed({required int listening, int? readingOffset}) async {
    SharedPreferences.setMockInitialValues({
      'resume:book:book:chapter': listening,
      'resume:book:book:position': 42.5,
      if (readingOffset != null) ...{
        'readPos_sourceChapter_book': listening,
        'readPos_offset_book': readingOffset,
      },
    });
    prefs = await SharedPreferences.getInstance();
    final now = DateTime.utc(2026, 11, 30);
    await LocalConversionJobStore(prefs).save(
      LocalConversionJob(
        bookId: 'book',
        jobId: 'job',
        status: LocalConversionJobStatus.completed,
        createdAt: now,
        updatedAt: now,
        currentChapterIndex: 2,
        completedOutputs: const ['/a/0.mp3', '/a/1.mp3', '/a/2.mp3'],
        conversionOptionsJson: jsonEncode({
          'language_overrides': [
            {'chapter_index': 1, 'start': 4, 'end': 7, 'language': 'en'},
          ],
        }),
        chapters: [
          for (final (index, name) in ['Cover', 'One', 'End'].indexed)
            LocalConversionChapter(
              index: index,
              name: name,
              status: 'completed',
              outputPath: '/a/$index.mp3',
            ),
        ],
      ),
    );
  }

  Future<void> migrate() async => expect(
    await ChapterLayoutMigration(prefs)
        .run('book', folded: folded, perFile: perFile),
    isTrue,
  );

  Future<LocalConversionJob> job() async =>
      (await LocalConversionJobStore(prefs).load('book', 'job'))!;

  test('audio of unsplit chapters is reused and split ones wait', () async {
    await seed(listening: 0);

    await migrate();
    await prefs.remove(ChapterLayoutMigration.doneKey('book'));
    await migrate();

    final moved = await job();
    expect(
      [for (final c in moved.chapters) (c.index, c.status, c.outputPath)],
      [
        (0, 'completed', '/a/0.mp3'),
        (1, 'pending', null),
        (2, 'pending', null),
        (3, 'pending', null),
        (4, 'completed', '/a/2.mp3'),
      ],
    );
    expect(moved.status, LocalConversionJobStatus.pending);
    expect(moved.completedOutputs, ['/a/0.mp3', '/a/2.mp3']);
    expect(moved.currentChapterIndex, 4);
    expect(jsonDecode(moved.conversionOptionsJson!)['language_overrides'], [
      {'chapter_index': 2, 'start': 0, 'end': 3, 'language': 'en'},
    ]);
  });

  test('the old record of the split audio stays in the backup', () async {
    await seed(listening: 0);

    await migrate();

    expect(
      prefs.getString(ChapterLayoutMigration.backupKey('book')),
      contains('/a/1.mp3'),
    );
  });

  test('an unsplit listening chapter keeps its seconds', () async {
    await seed(listening: 2);

    await migrate();

    expect(ResumeStore(prefs).loadBookPosition('book'), (
      chapter: 4,
      seconds: 42.5,
    ));
  });

  test('a split listening chapter follows the text position', () async {
    await seed(listening: 1, readingOffset: 9);

    await migrate();

    expect(ResumeStore(prefs).loadBookPosition('book'), (
      chapter: 3,
      seconds: 0.0,
    ));
  });

  test('without a text position it starts at the first file', () async {
    await seed(listening: 1);

    await migrate();

    expect(ResumeStore(prefs).loadBookPosition('book'), (
      chapter: 1,
      seconds: 0.0,
    ));
  });
}
