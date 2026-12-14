import 'dart:async';
import 'dart:convert';

import 'package:flutter_app/features/library/public_book_download.dart';
import 'package:flutter_app/features/library/public_book_search.dart';
import 'package:flutter_test/flutter_test.dart';

String _page({String? next, List<Map<String, Object?>>? results}) =>
    jsonEncode({
      'next': next,
      'results':
          results ??
          [
            {
              'id': 84,
              'title': 'Frankenstein',
              'authors': [
                {'name': 'Shelley, Mary Wollstonecraft'},
              ],
              'languages': ['en'],
              'copyright': false,
              'formats': {
                'application/epub+zip':
                    'https://www.gutenberg.org/ebooks/84.epub3.images',
                'text/html': 'https://www.gutenberg.org/ebooks/84.html.images',
              },
            },
            {
              'id': 1,
              'title': 'Still copyrighted',
              'authors': <Object>[],
              'languages': ['en'],
              'copyright': true,
              'formats': {
                'application/epub+zip':
                    'https://www.gutenberg.org/ebooks/1.epub3.images',
              },
            },
            {
              'id': 2,
              'title': 'Foreign host',
              'authors': <Object>[],
              'languages': ['en'],
              'copyright': false,
              'formats': {
                'application/epub+zip': 'https://evil.example/book.epub',
              },
            },
          ],
    });

void main() {
  test('the search URL asks Gutendex for public-domain books in the chosen language', () {
    final uri = PublicBookSearch.searchUri(
      'dom casmurro',
      PublicBookLanguage.pt,
      2,
    );
    expect(uri.host, 'gutendex.com');
    expect(uri.queryParameters, {
      'search': 'dom casmurro',
      'copyright': 'false',
      'page': '2',
      'languages': 'pt',
    });
    expect(
      PublicBookSearch.searchUri(
        'x',
        PublicBookLanguage.all,
        1,
      ).queryParameters.containsKey('languages'),
      isFalse,
    );
  });

  test(
    'decoding keeps only public-domain editions with a Gutenberg EPUB or PDF',
    () {
      final page = PublicBookSearch.decode(
        _page(next: 'https://gutendex.com/books/?page=2'),
      );
      expect(page.hasMore, isTrue);
      final book = page.books.single;
      expect(book.title, 'Frankenstein');
      expect(book.author, 'Shelley, Mary Wollstonecraft');
      expect(book.language, 'en');
      expect(book.format, PublicBookFormat.epub);
      expect(book.sourcePage, 'https://www.gutenberg.org/ebooks/84');
    },
  );

  test(
    'a failed first page falls back to the verified editions and says so',
    () async {
      final search = PublicBookSearch(
        fetch: (_) async => throw Exception('offline'),
      );
      final page = await search.search('alice', PublicBookLanguage.all, 1);
      expect(page.gutenbergUnavailable, isTrue);
      expect(page.books.single.title, "Alice's Adventures in Wonderland");
      expect(page.hasMore, isFalse);
      await expectLater(
        search.search('alice', PublicBookLanguage.all, 2),
        throwsException,
      );
    },
  );

  test(
    'a live page is returned as is; the Camara edition joins page one',
    () async {
      final search = PublicBookSearch(fetch: (_) async => _page());
      final first = await search.search('casmurro', PublicBookLanguage.pt, 1);
      expect(first.gutenbergUnavailable, isFalse);
      expect(first.books.map((book) => book.title), [
        'Dom Casmurro',
        'Frankenstein',
      ]);
      final second = await search.search('casmurro', PublicBookLanguage.pt, 2);
      expect(second.books.map((book) => book.title), ['Frankenstein']);
    },
  );

  test('downloads accept a Gutenberg edition from the live catalog and nothing else', () {
    expect(
      PublicBookDownload.acceptsSource(
        Uri.parse('https://www.gutenberg.org/ebooks/84.epub3.images'),
      ),
      isTrue,
    );
    expect(
      PublicBookDownload.acceptsSource(
        Uri.parse('https://gutenberg.org/cache/epub/84/pg84.epub'),
      ),
      isTrue,
    );
    expect(
      PublicBookDownload.acceptsSource(
        Uri.parse('http://www.gutenberg.org/ebooks/84.epub'),
      ),
      isFalse,
    );
    expect(
      PublicBookDownload.acceptsSource(
        Uri.parse('https://evil.example/84.epub'),
      ),
      isFalse,
    );
    expect(
      PublicBookDownload.acceptsSource(
        Uri.parse('https://user@www.gutenberg.org/x'),
      ),
      isFalse,
    );
  });

  group('resilience against a slow or failing Gutendex', () {
    test('one retry on a 5xx, then the live result is used', () async {
      var calls = 0;
      final search = PublicBookSearch(
        fetch: (uri) async {
          calls++;
          if (calls == 1) throw const PublicBookSearchHttpError(503);
          return _page();
        },
      );
      final page = await search.search(
        'frankenstein',
        PublicBookLanguage.en,
        1,
      );
      expect(calls, 2);
      expect(page.books.single.title, 'Frankenstein');
    });

    test('a second 5xx is not retried again', () async {
      var calls = 0;
      final search = PublicBookSearch(
        fetch: (uri) async {
          calls++;
          throw const PublicBookSearchHttpError(503);
        },
      );
      await expectLater(
        search.search('zzzz unknown', PublicBookLanguage.pt, 1),
        throwsA(isA<PublicBookSearchHttpError>()),
      );
      expect(calls, 2);
    });

    test('a 4xx is not retried', () async {
      var calls = 0;
      final search = PublicBookSearch(
        fetch: (uri) async {
          calls++;
          throw const PublicBookSearchHttpError(404);
        },
      );
      await expectLater(
        search.search('zzzz unknown', PublicBookLanguage.en, 1),
        throwsA(isA<PublicBookSearchHttpError>()),
      );
      expect(calls, 1);
    });

    test('a request past the time limit fails with a timeout error', () async {
      final search = PublicBookSearch(
        timeout: const Duration(milliseconds: 20),
        fetch: (uri) => Completer<String>().future,
      );
      await expectLater(
        search.search('victor hugo', PublicBookLanguage.pt, 1),
        throwsA(isA<PublicBookSearchTimeout>()),
      );
    });

    test('a repeated query is served from the cache', () async {
      var calls = 0;
      final search = PublicBookSearch(
        fetch: (uri) async {
          calls++;
          return _page();
        },
      );
      await search.search('Frankenstein', PublicBookLanguage.en, 1);
      final again = await search.search(
        ' frankenstein ',
        PublicBookLanguage.en,
        1,
      );
      expect(calls, 1);
      expect(again.books.single.title, 'Frankenstein');
    });
  });
}
