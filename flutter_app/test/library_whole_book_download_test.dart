import 'dart:io';

import 'package:flutter_app/features/conversion/local_conversion_record.dart';
import 'package:flutter_app/features/library/storage/local_conversion_store.dart';
import 'package:flutter_app/features/library/whole_book_download.dart';
import 'package:flutter_test/flutter_test.dart';

LocalConversionJob _job(String bookId, List<LocalConversionChapter> chapters) =>
    LocalConversionJob(
      bookId: bookId,
      jobId: 'local-$bookId',
      status: LocalConversionJobStatus.completed,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      chapters: chapters,
    );

LocalConversionHistory _history(List<LocalConversionJob> jobs) =>
    LocalConversionHistory(jobs: jobs, unreadableKeys: const []);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('whole-book-'));
  tearDown(() => dir.deleteSync(recursive: true));

  String audio(String name) =>
      (File('${dir.path}/$name')..writeAsStringSync('x')).path;

  test(
    'a book with converted audio downloads straight to offline listening',
    () {
      final history = _history([
        _job('a', [
          LocalConversionChapter(
            index: 0,
            name: 'c0',
            status: 'completed',
            outputPath: audio('0.mp3'),
          ),
          const LocalConversionChapter(index: 1, name: 'c1'),
        ]),
      ]);
      expect(
        wholeBookDownloadPlan('a', history),
        WholeBookDownloadPlan.download,
      );
    },
  );

  test('a book with no audio still opens Convert', () {
    final history = _history([
      _job('a', [const LocalConversionChapter(index: 0, name: 'c0')]),
      _job('other', [
        LocalConversionChapter(
          index: 0,
          name: 'c0',
          status: 'completed',
          outputPath: audio('o.mp3'),
        ),
      ]),
    ]);
    expect(wholeBookDownloadPlan('a', history), WholeBookDownloadPlan.convert);
    expect(
      wholeBookDownloadPlan('missing', history),
      WholeBookDownloadPlan.convert,
    );
    expect(wholeBookDownloadPlan('a', null), WholeBookDownloadPlan.convert);
  });

  test('a completed chapter whose file is gone does not count as audio', () {
    final history = _history([
      _job('a', [
        const LocalConversionChapter(
          index: 0,
          name: 'c0',
          status: 'completed',
          outputPath: '/gone.mp3',
        ),
      ]),
    ]);
    expect(wholeBookDownloadPlan('a', history), WholeBookDownloadPlan.convert);
  });
}
