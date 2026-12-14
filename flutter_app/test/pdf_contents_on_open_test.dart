import 'package:flutter_app/features/reader/reader_toc_rows.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';

EbookFulltext _book() => EbookFulltext.fromJson({
  'jobId': 'b',
  'bookTitle': 'T',
  'chapters': [
    {'index': 0, 'name': 'One', 'text': 'a', 'sourcePath': 'page-1'},
    {'index': 1, 'name': 'Two', 'text': 'b', 'sourcePath': 'page-5'},
  ],
  'toc': [
    {'title': 'One', 'level': 1, 'chapterIndex': 1},
    {'title': 'Two', 'level': 1, 'chapterIndex': 2},
  ],
});

void main() {
  test('an unparsed PDF gets its contents from a parse on open', () async {
    var parses = 0;
    final rows = await loadPdfContents(
      readCached: () async => null,
      parseAndCache: () async {
        parses++;
        return _book();
      },
    );
    expect(parses, 1);
    expect(rows.map((r) => r.page), [1, 5]);
  });

  test('a cached parse is not parsed again', () async {
    final rows = await loadPdfContents(
      readCached: () async => _book(),
      parseAndCache: () async => fail('must not parse'),
    );
    expect(rows, hasLength(2));
  });
}
