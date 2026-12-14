import 'dart:io';

import 'package:flutter_app/features/conversion/local_conversion_job.dart';
import 'package:flutter_app/features/library/whole_book_download.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  LocalConversionChapter done(int index) => LocalConversionChapter(
    index: index,
    name: 'c$index',
    status: 'completed',
    outputPath: audio('$index.mp3'),
  );

  test('asks converter-core with the total and the chapters on disk and '
      'uses its wholeBook answer as is', () {
    final history = _history([
      _job('a', [
        done(0),
        const LocalConversionChapter(index: 1, name: 'c1'),
        done(2),
      ]),
    ]);
    Map<String, dynamic>? sent;
    final chapters = wholeBookChapters(
      'a',
      history,
      core: (request) {
        sent = request;
        return {
          'wholeBook': [0, 1, 2],
        };
      },
    );
    expect(chapters, [0, 1, 2]);
    expect(sent!['wholeBook'], {
      'total': 3,
      'converted': [0, 2],
    });
    expect(sent!['events'], isEmpty);
  });

  test('no wholeBook in the core answer means the Convert screen', () {
    final history = _history([_job('a', const [])]);
    expect(
      wholeBookChapters('a', history, core: (_) => {'chapters': {}}),
      isNull,
    );
    expect(
      wholeBookChapters(
        'a',
        null,
        core: (_) => {
          'wholeBook': [0],
        },
      ),
      isNull,
    );
  });

  test(
    "another book's audio and a file that is gone are not converted audio",
    () {
      final gone = LocalConversionChapter(
        index: 0,
        name: 'c0',
        status: 'completed',
        outputPath: '${dir.path}/missing.mp3',
      );
      final history = _history([
        _job('a', [gone]),
        _job('b', [done(0)]),
      ]);
      Map<String, dynamic>? sent;
      wholeBookChapters(
        'a',
        history,
        core: (request) {
          sent = request;
          return {};
        },
      );
      expect((sent!['wholeBook'] as Map)['converted'], isEmpty);
    },
  );

  test('a failing core means the Convert screen, not a Dart rule', () {
    final history = _history([
      _job('a', [done(0)]),
    ]);
    expect(
      wholeBookChapters('a', history, core: (_) => throw StateError('no ffi')),
      isNull,
    );
  });

  test('a new whole-book job reuses the chapters 0 and 1 already converted '
      'with the same voice, so only the rest is left to convert', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final coordinator = ConversionJobCoordinator(
      LocalConversionJobStore(prefs),
    );
    final earlier = _job('b', [
      done(0),
      done(1),
    ]).copyWith(jobId: 'convert-tab', conversionOptionsJson: '{"v":1}');
    final fresh = await coordinator.createJob(
      bookId: 'b',
      jobId: 'local-b',
      conversionOptionsJson: '{"v":1}',
      chapters: [
        for (var i = 0; i < 4; i++) LocalConversionChapterSpec(i, 'c$i'),
      ],
    );
    final job = await adoptEarlierAudio(
      coordinator,
      fresh,
      _history([earlier]),
    );
    expect(
      [for (final c in job.chapters) c.status],
      ['completed', 'completed', 'pending', 'pending'],
    );
  });
}
