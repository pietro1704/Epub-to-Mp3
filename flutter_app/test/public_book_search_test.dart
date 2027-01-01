import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_app/features/library/public_book_download.dart';
import 'package:flutter_app/features/library/public_book_search.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _book(
  int id, {
  String provider = 'gutenberg',
  String title = 'Frankenstein',
  List<Map<String, String>>? files,
}) => {
  'provider': provider,
  'id': id,
  'title': title,
  'authors': ['Shelley, Mary Wollstonecraft'],
  'languages': ['en'],
  'files':
      files ??
      [
        {
          'format': 'epub',
          'url': 'https://www.gutenberg.org/ebooks/$id.epub3.images',
        },
      ],
  'source': 'https://www.gutenberg.org/ebooks/$id',
};

String _answer(
  String state, {
  List<Map<String, Object?>> books = const [],
  bool hasMore = false,
}) => jsonEncode({'state': state, 'books': books, 'hasMore': hasMore});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Regression (2026-12-30): the search asked a third-party index that stopped answering, so no
  // platform found a book. The app now asks its own converter, which owns the catalog.
  test('a search asks the embedded converter and lists its books', () async {
    const channel = MethodChannel('epub_to_mp3/embedded_converter');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return jsonEncode({
        'state': 'results',
        'books': [
          {
            'provider': 'gutenberg',
            'id': 74,
            'title': 'The Adventures of Tom Sawyer, Complete',
            'authors': ['Twain, Mark'],
            'languages': ['en'],
            'files': [
              {
                'format': 'epub',
                'url': 'https://www.gutenberg.org/ebooks/74.epub3.images',
              },
            ],
            'source': 'https://www.gutenberg.org/ebooks/74',
          },
        ],
        'hasMore': false,
      });
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final page = await PublicBookSearch().search(
      'tom sawyer',
      PublicBookLanguage.en,
      1,
    );

    expect(page.books.map((book) => book.title), [
      'The Adventures of Tom Sawyer, Complete',
    ]);
    expect(page.books.single.author, 'Twain, Mark');
    expect(calls.single.method, 'publicBooks');
    final arguments = calls.single.arguments as Map;
    expect(jsonDecode(arguments['request'] as String), {
      'query': 'tom sawyer',
      'language': 'en',
      'page': 1,
    });
  });

  test('the request carries the query, language, page and cache folder', () async {
    final requests = <Object?>[];
    final search = PublicBookSearch(
      call: (request) async {
        requests.add(jsonDecode(request));
        return _answer('noResults');
      },
      cacheDirectory: () async => '/caches/PublicBooks',
    );
    final page = await search.search('dom casmurro', PublicBookLanguage.pt, 2);
    expect(page.books, isEmpty);
    expect(page.hasMore, isFalse);
    expect(page.gutenbergUnavailable, isFalse);
    expect(requests, [
      {
        'query': 'dom casmurro',
        'language': 'pt',
        'page': 2,
        'cacheDir': '/caches/PublicBooks',
      },
    ]);
  });

  test(
    'only editions of known providers with supported trusted files are listed',
    () {
      final page = PublicBookSearch.decode(
        _answer(
          'results',
          hasMore: true,
          books: [
            _book(84),
            _book(1, provider: 'elsewhere', title: 'Unknown provider'),
            _book(
              2,
              title: 'Foreign host',
              files: [
                {'format': 'epub', 'url': 'https://evil.example/book.epub'},
              ],
            ),
            _book(
              3,
              title: 'Unsupported format',
              files: [
                {
                  'format': 'mobi',
                  'url': 'https://www.gutenberg.org/ebooks/3.kf8.images',
                },
              ],
            ),
            _book(
              4,
              title: 'PDF only',
              files: [
                {
                  'format': 'pdf',
                  'url': 'https://www.gutenberg.org/files/4/4-pdf.pdf',
                },
              ],
            ),
          ],
        ),
      );
      expect(page.hasMore, isTrue);
      expect(page.books.map((book) => book.title), ['Frankenstein', 'PDF only']);
      final book = page.books.first;
      expect(book.author, 'Shelley, Mary Wollstonecraft');
      expect(book.language, 'en');
      expect(book.source, 'Project Gutenberg');
      expect(book.format, PublicBookFormat.epub);
      expect(book.sourcePage, 'https://www.gutenberg.org/ebooks/84');
      expect(page.books.last.format, PublicBookFormat.pdf);
    },
  );

  test('a Wikisource work is listed only with its own exported EPUB', () {
    const epub =
        'https://ws-export.wmcloud.org/?format=epub&lang=pt&page=Mem%C3%B3rias_P%C3%B3stumas';
    Map<String, Object?> work(String url) => {
      'provider': 'wikisource',
      'id': 5988,
      'title': 'Memórias Póstumas de Brás Cubas',
      'authors': <String>[],
      'languages': ['pt'],
      'files': [
        {'format': 'epub', 'url': url},
      ],
      'source': 'https://pt.wikisource.org/wiki/Mem%C3%B3rias_P%C3%B3stumas',
    };
    final page = PublicBookSearch.decode(
      _answer(
        'results',
        books: [
          work(epub),
          work('https://ws-export.wmcloud.org.example.com/?format=epub'),
          work('http://ws-export.wmcloud.org/?format=epub'),
          work('https://pt.wikisource.org/wiki/Iracema'),
        ],
      ),
    );
    final book = page.books.single;
    expect(book.source, 'Wikisource');
    expect(book.author, isEmpty);
    expect(book.language, 'pt');
    expect(book.downloadUri.toString(), epub);
    expect(
      book.sourcePage,
      'https://pt.wikisource.org/wiki/Mem%C3%B3rias_P%C3%B3stumas',
    );
  });

  test('an unavailable catalog lists the verified editions and says so', () {
    final page = PublicBookSearch.decode(
      _answer(
        'catalogUnavailable',
        books: [
          _book(
            11,
            title: "Alice's Adventures in Wonderland",
            files: [
              {'format': 'epub', 'url': gutenbergEpubUrls[11]!},
            ],
          ),
        ],
      ),
    );
    expect(page.gutenbergUnavailable, isTrue);
    expect(page.books.single.title, "Alice's Adventures in Wonderland");
    expect(page.hasMore, isFalse);
  });

  group('a search that cannot answer fails instead of listing nothing', () {
    test('a failed answer', () {
      expect(
        () => PublicBookSearch.decode(_answer('failed')),
        throwsA(isA<PublicBookSearchFailed>()),
      );
    });

    test('an unreadable answer', () {
      for (final answer in ['', 'not json', '[]', '{}', '{"books":[]}']) {
        expect(
          () => PublicBookSearch.decode(answer),
          throwsA(isA<PublicBookSearchFailed>()),
          reason: answer,
        );
      }
    });

    test('no answer', () async {
      final search = PublicBookSearch(
        call: (_) async => null,
        cacheDirectory: () async => null,
      );
      await expectLater(
        search.search('no such book', PublicBookLanguage.all, 1),
        throwsA(isA<PublicBookSearchFailed>()),
      );
    });

    test('a converter error', () async {
      final search = PublicBookSearch(
        call: (_) async => throw PlatformException(code: 'EMBEDDED_UNAVAILABLE'),
        cacheDirectory: () async => null,
      );
      await expectLater(
        search.search('no such book', PublicBookLanguage.all, 1),
        throwsA(isA<PublicBookSearchFailed>()),
      );
    });

    test('an answer past the time limit', () async {
      final search = PublicBookSearch(
        call: (_) => Completer<String?>().future,
        cacheDirectory: () async => null,
        timeout: const Duration(milliseconds: 10),
      );
      await expectLater(
        search.search('no such book', PublicBookLanguage.all, 1),
        throwsA(isA<PublicBookSearchTimeout>()),
      );
    });
  });

  test(
    'without an answer the first page offers the verified editions that match',
    () async {
      final search = PublicBookSearch(
        call: (_) async => null,
        cacheDirectory: () async => null,
      );
      final page = await search.search('alice', PublicBookLanguage.all, 1);
      expect(page.gutenbergUnavailable, isTrue);
      expect(page.books.single.title, "Alice's Adventures in Wonderland");
      expect(page.hasMore, isFalse);
      await expectLater(
        search.search('alice', PublicBookLanguage.all, 2),
        throwsA(isA<PublicBookSearchFailed>()),
      );
    },
  );

  test('downloads accept a Gutenberg edition from the catalog and nothing else', () {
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
}
