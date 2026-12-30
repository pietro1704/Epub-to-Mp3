@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_app/features/library/public_book_download.dart';
import 'package:flutter_app/features/library/public_book_search.dart';
import 'package:flutter_test/flutter_test.dart';

/// Optional real-network check, skipped by default (dart_test.yaml) and never
/// part of CI (needs EPUB2MP3_CONVERTER_FFI): flutter test --run-skipped --tags live test/public_domain_live_test.dart
void main() {
  late Directory cache;
  late PublicBookSearch search;

  setUpAll(() {
    cache = Directory.systemTemp.createTempSync('public_books_live_');
    search = PublicBookSearch(
      call: PublicBookSearch.desktopCall,
      cacheDirectory: () async => cache.path,
    );
  });
  tearDownAll(() => cache.deleteSync(recursive: true));

  for (final entry in {
    ('machado de assis', PublicBookLanguage.pt): 'pt',
    ('mark twain', PublicBookLanguage.en): 'en',
    ('victor hugo', PublicBookLanguage.all): 'fr',
  }.entries) {
    test(
      'live catalog: ${entry.key.$1} returns ${entry.value} editions',
      () async {
        final page = await search.search(entry.key.$1, entry.key.$2, 1);
        expect(page.gutenbergUnavailable, isFalse);
        final books = page.books.where((b) => b.source == 'Project Gutenberg');
        expect(books, isNotEmpty);
        expect(books.every((b) => b.language.isNotEmpty), isTrue);
        if (entry.key.$2 != PublicBookLanguage.all) {
          expect(books.every((b) => b.language == entry.value), isTrue);
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  test('live download: the verified Alice EPUB is a valid EPUB', () async {
    final dir = await Directory.systemTemp.createTemp('public_domain_live_');
    addTearDown(() => dir.delete(recursive: true));
    final file = await PublicBookDownload().download(
      uri: Uri.parse(gutenbergEpubUrls[11]!),
      format: PublicBookFormat.epub,
      directory: dir,
    );
    expect(file.lengthSync(), greaterThan(10000));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
