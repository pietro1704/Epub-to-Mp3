import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'public_book_catalog.dart';
import 'public_book_download.dart';

/// The language filter of the 16e discovery screen.
enum PublicBookLanguage { all, pt, en }

class PublicBookPage {
  const PublicBookPage({
    required this.books,
    required this.hasMore,
    this.gutenbergUnavailable = false,
  });

  final List<PublicBook> books;
  final bool hasMore;

  /// The live catalog failed and [books] are the verified editions that match.
  final bool gutenbergUnavailable;
}

/// Live Project Gutenberg search through Gutendex, like the 16e
/// (`PublicDomainCatalog.swift`): public-domain editions only, with the verified
/// editions as the fallback when the first page cannot be fetched.
class PublicBookSearch {
  PublicBookSearch({Future<String> Function(Uri uri)? fetch})
    : _fetch = fetch ?? _get;

  static const _host = 'gutendex.com';
  static const _maxBytes = 4 * 1024 * 1024;
  static const _timeout = Duration(seconds: 20);

  static final brazilianCatalog = Uri.parse(
    'https://meclivros.mec.gov.br/search',
  );

  final Future<String> Function(Uri uri) _fetch;

  static Uri searchUri(String query, PublicBookLanguage language, int page) =>
      Uri.https(_host, '/books/', {
        'search': query,
        'copyright': 'false',
        'page': '$page',
        if (language != PublicBookLanguage.all) 'languages': language.name,
      });

  static PublicBookPage decode(String body) {
    final json = jsonDecode(body) as Map<String, dynamic>;
    final books = <PublicBook>[];
    for (final record in (json['results'] as List? ?? const [])) {
      final book = _book(record);
      if (book != null) books.add(book);
    }
    return PublicBookPage(books: books, hasMore: json['next'] != null);
  }

  static PublicBook? _book(Object? record) {
    if (record is! Map || record['copyright'] != false) return null;
    final id = record['id'];
    final title = record['title'];
    final formats = record['formats'];
    if (id is! int || id <= 0 || title is! String || title.isEmpty) return null;
    if (formats is! Map) return null;
    String? file(String mediaType) {
      final value = formats[mediaType];
      return value is String &&
              PublicBookDownload.acceptsSource(Uri.parse(value))
          ? value
          : null;
    }

    final epub = file('application/epub+zip');
    final pdf = file('application/pdf');
    if (epub == null && pdf == null) return null;
    final authors = [
      for (final author in (record['authors'] as List? ?? const []))
        if (author is Map && author['name'] is String) author['name'] as String,
    ];
    final languages = (record['languages'] as List? ?? const [])
        .whereType<String>();
    return PublicBook(
      title: title,
      author: authors.join(', '),
      language: languages.firstOrNull ?? '',
      source: 'Project Gutenberg',
      sourcePage: 'https://www.gutenberg.org/ebooks/$id',
      epub: epub,
      pdf: pdf,
    );
  }

  Future<PublicBookPage> search(
    String query,
    PublicBookLanguage language,
    int page,
  ) async {
    List<PublicBook> verified() => [
      for (final book in searchPublicBooks(query, language.name))
        if (language == PublicBookLanguage.all ||
            book.language == language.name)
          book,
    ];
    final local = page == 1
        ? [
            for (final book in verified())
              if (book.source != 'Project Gutenberg') book,
          ]
        : const <PublicBook>[];
    try {
      final live = decode(await _fetch(searchUri(query, language, page)));
      return PublicBookPage(
        books: [...local, ...live.books],
        hasMore: live.hasMore,
      );
    } on Exception {
      if (page != 1 || verified().isEmpty) rethrow;
      return PublicBookPage(
        books: verified(),
        hasMore: false,
        gutenbergUnavailable: true,
      );
    }
  }

  static Future<String> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Public book search returned ${response.statusCode}',
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_timeout)) {
        bytes.add(chunk);
        if (bytes.length > _maxBytes) {
          throw const FormatException('Public book search page is too large');
        }
      }
      return utf8.decode(bytes.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}
