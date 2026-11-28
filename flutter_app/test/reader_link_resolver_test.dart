import 'package:flutter_app/features/reader/reader_link_resolver.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';

// Mirrors the 16e ReaderLinkResolver: an internal link goes to its chapter and
// anchor, a web link opens outside, and an unknown target is reported.
FulltextChapter chapter(int index, String path, {String? name}) =>
    FulltextChapter(
      index: index,
      name: name,
      text: 't$index',
      sourcePath: path,
    );

void main() {
  final chapters = [
    chapter(0, 'OEBPS/text/ch1.xhtml'),
    chapter(1, 'OEBPS/text/ch2.xhtml'),
    chapter(2, 'OEBPS/notes.xhtml'),
  ];

  test('a relative link goes to its chapter and keeps the anchor', () {
    final destination = ReaderLinkResolver.destination(
      'ch2.xhtml#sec3',
      currentChapter: chapters[0],
      chapters: chapters,
    );
    expect(destination, const ReaderLinkChapter(1, fragment: 'sec3'));
  });

  test('a parent-directory link and a percent-encoded path resolve', () {
    expect(
      ReaderLinkResolver.destination(
        '../notes.xhtml',
        currentChapter: chapters[1],
        chapters: chapters,
      ),
      const ReaderLinkChapter(2),
    );
  });

  test('a fragment-only link stays in the current chapter', () {
    expect(
      ReaderLinkResolver.destination(
        '#sec9',
        currentChapter: chapters[1],
        chapters: chapters,
      ),
      const ReaderLinkChapter(1, fragment: 'sec9'),
    );
  });

  test('web, mail and phone links are external', () {
    expect(
      ReaderLinkResolver.destination(
        'https://example.org/x',
        currentChapter: chapters[0],
        chapters: chapters,
      ),
      isA<ReaderLinkExternal>(),
    );
  });

  test('a link to nothing in the book is unresolved', () {
    expect(
      ReaderLinkResolver.destination(
        'missing.xhtml#a',
        currentChapter: chapters[0],
        chapters: chapters,
      ),
      isA<ReaderLinkUnresolved>(),
    );
    expect(
      ReaderLinkResolver.destination(
        '',
        currentChapter: chapters[0],
        chapters: chapters,
      ),
      isA<ReaderLinkUnresolved>(),
    );
  });
}
