import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../conversion/converter_core_json.dart';
import '../conversion/desktop_ffi_bindings.dart';
import 'public_book_catalog.dart';
import 'public_book_download.dart';

/// The language filter of the 16e discovery screen.
enum PublicBookLanguage { all, pt, en }

/// The search ended without an answer the screen can list.
class PublicBookSearchFailed implements Exception {
  const PublicBookSearchFailed(this.reason);
  final String reason;
  @override
  String toString() => 'Public book search failed: $reason';
}

/// The search did not answer within the time limit.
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

  /// The catalog could not be loaded and [books] are the verified editions that match.
  final bool gutenbergUnavailable;
}

/// Sends one JSON request of the Rust public-books contract; null when it cannot be answered.
typedef PublicBooksCall = Future<String?> Function(String request);

typedef _PublicBooksNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

/// Public-domain search, like the 16e (`PublicDomainCatalog.swift`): converter-core loads the
/// Project Gutenberg catalog, asks Wikisource, matches, orders and pages; this class only maps
/// its answer.
class PublicBookSearch {
  PublicBookSearch({
    PublicBooksCall? call,
    Future<String?> Function()? cacheDirectory,
    Duration timeout = const Duration(seconds: 90),
  }) : _call = call ?? platformCall(),
       _cacheDirectory = cacheDirectory ?? _platformCacheDirectory,
       _limit = timeout;

  final PublicBooksCall _call;
  final Future<String?> Function() _cacheDirectory;
  final Duration _limit;

  static const wikisource = 'Wikisource';
  static const _sources = {
    'gutenberg': 'Project Gutenberg',
    'camara': 'Edições Câmara',
    'brasiliana': 'BBM-USP',
    'wikisource': wikisource,
  };

  static final brazilianCatalog = Uri.parse(
    'https://meclivros.mec.gov.br/search',
  );

  /// Android asks the embedded converter over its channel; desktop loads the library.
  static PublicBooksCall platformCall() =>
      defaultTargetPlatform == TargetPlatform.android ? _android : desktopCall;

  static Future<String?> _android(String request) =>
      const MethodChannel('epub_to_mp3/embedded_converter')
          .invokeMethod<String>('publicBooks', {'request': request});

  static Future<String?> desktopCall(String request) {
    final library = converterLibraryPath();
    return Isolate.run(() => _native(library, request));
  }

  /// Where the catalog copy is kept. Android's host adds its own cache folder.
  static Future<String?> _platformCacheDirectory() async {
    if (defaultTargetPlatform == TargetPlatform.android) return null;
    final caches = await getApplicationCacheDirectory();
    return '${caches.path}/PublicBooks';
  }

  /// One page of matches. When the converter cannot answer, the first page still offers the
  /// verified editions that match, flagged as such.
  Future<PublicBookPage> search(
    String query,
    PublicBookLanguage language,
    int page,
  ) async {
    try {
      return await _converterPage(query, language, page);
    } on Exception {
      final verified = [
        if (page == 1)
          for (final book in searchPublicBooks(query, language.name))
            if (language == PublicBookLanguage.all ||
                book.language == language.name)
              book,
      ];
      if (verified.isEmpty) rethrow;
      return PublicBookPage(
        books: verified,
        hasMore: false,
        gutenbergUnavailable: true,
      );
    }
  }

  Future<PublicBookPage> _converterPage(
    String query,
    PublicBookLanguage language,
    int page,
  ) async {
    final String? answer;
    try {
      answer = await _ask(query, language, page).timeout(
        _limit,
        onTimeout: () => throw const PublicBookSearchTimeout(),
      );
    } on PlatformException catch (error) {
      throw PublicBookSearchFailed(error.message ?? error.code);
    } on MissingPluginException catch (error) {
      throw PublicBookSearchFailed(error.message ?? 'no converter');
    }
    if (answer == null) throw const PublicBookSearchFailed('no answer');
    return decode(answer);
  }

  Future<String?> _ask(
    String query,
    PublicBookLanguage language,
    int page,
  ) async {
    final cacheDir = await _cacheDirectory();
    return _call(
      jsonEncode({
        'query': query,
        'language': language.name,
        'page': page,
        'cacheDir': ?cacheDir,
      }),
    );
  }

  /// The page of one Rust answer; a failed or unreadable answer throws instead of listing nothing.
  static PublicBookPage decode(String answer) {
    final Object? json;
    try {
      json = jsonDecode(answer);
    } on FormatException {
      throw const PublicBookSearchFailed('unreadable answer');
    }
    if (json is! Map) throw const PublicBookSearchFailed('unreadable answer');
    final state = json['state'];
    if (state != 'results' &&
        state != 'noResults' &&
        state != 'catalogUnavailable') {
      throw PublicBookSearchFailed('$state');
    }
    final records = json['books'];
    final books = <PublicBook>[];
    for (final record in records is List ? records : const <Object?>[]) {
      final book = _book(record);
      if (book != null) books.add(book);
    }
    return PublicBookPage(
      books: books,
      hasMore: json['hasMore'] == true,
      gutenbergUnavailable: state == 'catalogUnavailable',
    );
  }

  static PublicBook? _book(Object? record) {
    if (record is! Map) return null;
    final source = _sources[record['provider']];
    final title = record['title'];
    final files = record['files'];
    if (source == null || title is! String || title.isEmpty || files is! List) {
      return null;
    }
    String? file(String format) {
      for (final entry in files) {
        if (entry is! Map || entry['format'] != format) continue;
        final url = entry['url'];
        final uri = url is String ? Uri.tryParse(url) : null;
        if (uri != null && PublicBookDownload.acceptsSource(uri)) {
          return url as String;
        }
      }
      return null;
    }

    final epub = file('epub');
    final pdf = file('pdf');
    if (epub == null && pdf == null) return null;
    List<String> strings(Object? value) =>
        value is List ? value.whereType<String>().toList() : const [];
    final page = record['source'];
    return PublicBook(
      title: title,
      author: strings(record['authors']).join(', '),
      language: strings(record['languages']).firstOrNull ?? '',
      source: source,
      sourcePage: page is String && page.startsWith('https://') ? page : null,
      epub: epub,
      pdf: pdf,
    );
  }
}

String? _native(String libraryPath, String request) {
  final library = ffi.DynamicLibrary.open(libraryPath);
  final search = library.lookupFunction<_PublicBooksNative, _PublicBooksNative>(
    'converter_public_books_json_v1',
  );
  final free = library.lookupFunction<FfiStringNative, FfiStringDart>(
    'converter_string_free',
  );
  final input = request.toNativeUtf8();
  try {
    final result = search(input);
    if (result == ffi.nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      free(result);
    }
  } finally {
    malloc.free(input);
  }
}
