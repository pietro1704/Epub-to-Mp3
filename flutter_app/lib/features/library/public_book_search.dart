import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'public_book_catalog.dart';
import 'public_book_download.dart';

/// The language filter of the 16e discovery screen.
enum PublicBookLanguage { all, pt, en }

/// A non-200 answer from the catalog; [status] 5xx is retried once.
class PublicBookSearchHttpError extends HttpException {
  const PublicBookSearchHttpError(this.status)
    : super('Public book search returned $status');
  final int status;
}

/// The catalog did not answer within the time limit.
class PublicBookSearchTimeout implements Exception {
  const PublicBookSearchTimeout();
  @override
  String toString() => 'Public book search timed out';
}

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
  PublicBookSearch({
    Future<String> Function(Uri uri)? fetch,
    Duration timeout = _timeout,
    Map<String, ({DateTime at, PublicBookPage page})>? cache,
  }) : _fetch = fetch ?? _get,
       _limit = timeout,
       _cache = cache ?? (fetch == null ? _shared : {});

  /// Recent queries, shared by every search the app opens (live catalog only).
  static final _shared = <String, ({DateTime at, PublicBookPage page})>{};
  static const _cacheTtl = Duration(minutes: 15);
  static const _cacheSize = 30;
  final Duration _limit;
  final Map<String, ({DateTime at, PublicBookPage page})> _cache;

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
    final key = '${query.trim().toLowerCase()}|${language.name}|$page';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.page;
    }
    try {
      final live = decode(
        await _fetchWithRetry(searchUri(query, language, page)),
      );
      final result = PublicBookPage(
        books: [...local, ...live.books],
        hasMore: live.hasMore,
      );
      if (_cache.length >= _cacheSize) _cache.remove(_cache.keys.first);
      _cache[key] = (at: DateTime.now(), page: result);
      return result;
    } on Exception {
      if (page != 1 || verified().isEmpty) rethrow;
      return PublicBookPage(
        books: verified(),
        hasMore: false,
        gutenbergUnavailable: true,
      );
    }
  }

  /// One try plus one retry on a 5xx, each bounded by the time limit.
  Future<String> _fetchWithRetry(Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _fetch(uri).timeout(
          _limit,
          onTimeout: () => throw const PublicBookSearchTimeout(),
        );
      } on PublicBookSearchHttpError catch (e) {
        if (attempt > 0 || e.status < 500) rethrow;
      }
    }
  }

  static Future<String> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.followRedirects = false;
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw PublicBookSearchHttpError(response.statusCode);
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
