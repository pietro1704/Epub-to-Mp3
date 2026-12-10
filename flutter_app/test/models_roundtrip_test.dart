import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ChapterProgress decodes camelCase wire format', () {
    final chapter = ChapterProgress.fromJson({
      'index': 0,
      'name': 'Prologue',
      'status': 'completed',
      'downloadUrl': 'file:///audio/0.mp3',
      'progressRatio': 1.0,
      'futureRustField': true,
    });
    expect(chapter.displayTitle, 'Prologue');
    expect(chapter.isCompleted, true);
  });

  test('EbookFulltext decodes', () {
    final ft = EbookFulltext.fromJson({
      'jobId': 'z',
      'bookTitle': 'Z',
      'chapters': [
        {'index': 0, 'name': 'Ch1', 'text': 'Hi.'},
      ],
    });
    expect(ft.chapters.first.name, 'Ch1');
  });
}
