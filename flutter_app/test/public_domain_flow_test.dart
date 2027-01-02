import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/library/public_book_catalog.dart';
import 'package:flutter_app/features/library/public_book_discovery_sheet.dart';
import 'package:flutter_app/features/library/public_book_download.dart';
import 'package:flutter_app/features/library/public_book_import.dart';
import 'package:flutter_app/features/library/public_book_search.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/public_book_http_fakes.dart';

/// The recorded Project Gutenberg catalog (the Rust fixture, a few real rows), searched by the
/// real converter library. CI never touches the network; public_domain_live_test.dart does.
PublicBookSearch _recordedSearch() {
  final cache = Directory.systemTemp.createTempSync('public_books_catalog_');
  addTearDown(() => cache.deleteSync(recursive: true));
  File('${cache.path}/pg_catalog.csv.gz').writeAsBytesSync(
    File(
      '../crates/converter-core/tests/fixtures/pg_catalog.csv.gz',
    ).readAsBytesSync(),
  );
  return PublicBookSearch(
    call: (request) => PublicBookSearch.desktopCall(
      jsonEncode({...jsonDecode(request) as Map, 'catalogOnly': true}),
    ),
    cacheDirectory: () async => cache.path,
  );
}

final _withoutCore = ConverterCoreJson.available
    ? null
    : 'needs the converter library (EPUB2MP3_CONVERTER_FFI)';

Iterable<PublicBook> _gutenberg(PublicBookPage page) =>
    page.books.where((book) => book.source == 'Project Gutenberg');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('offline catalog', () {
    test('accents and case never block a match', () {
      expect(searchPublicBooks('PAPEIS avulsos', 'pt').map((b) => b.title), [
        'Papéis Avulsos',
      ]);
    });

    test('Brazilian and American works are in the verified catalog', () {
      expect(searchPublicBooks('machado', 'pt'), isNotEmpty);
      expect(searchPublicBooks('twain', 'en'), isNotEmpty);
      expect(searchPublicBooks('austen', 'en'), isNotEmpty);
    });
  });

  group('recorded catalog searched by the converter', () {
    test(
      'Brazilian works: pt filter returns Machado de Assis in Portuguese',
      () async {
        final page = await _recordedSearch().search(
          'machado de assis',
          PublicBookLanguage.pt,
          1,
        );
        final titles = page.books.map((b) => b.title);
        expect(titles, contains('Dom Casmurro'));
        expect(titles, contains('Papeis Avulsos'));
        expect(page.gutenbergUnavailable, isFalse);
        for (final book in _gutenberg(page)) {
          expect(book.language, 'pt');
          expect(book.author, contains('Machado de Assis'));
        }
      },
    );

    test('American works: en filter returns Mark Twain in English', () async {
      final page = await _recordedSearch().search(
        'mark twain',
        PublicBookLanguage.en,
        1,
      );
      expect(_gutenberg(page).map((b) => b.sourcePage), [
        'https://www.gutenberg.org/ebooks/74',
        'https://www.gutenberg.org/ebooks/76',
      ]);
      for (final book in _gutenberg(page)) {
        expect(book.language, 'en');
        expect(book.format, PublicBookFormat.epub);
      }
    });

    test('a title search does not need the author or the accents', () async {
      final page = await _recordedSearch().search(
        'MISERABLES',
        PublicBookLanguage.all,
        1,
      );
      expect(page.books.single.title, 'Les misérables Tome I: Fantine');
    });

    test('a query with no edition answers with no results', () async {
      final page = await _recordedSearch().search(
        'zzzz no such book',
        PublicBookLanguage.all,
        1,
      );
      expect(page.books, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.gutenbergUnavailable, isFalse);
    });

    for (final other in {
      'victor hugo': 'fr',
      'goethe': 'de',
      'cervantes': 'es',
    }.entries) {
      test(
        'other languages (${other.value}): the all filter lists them',
        () async {
          final page = await _recordedSearch().search(
            other.key,
            PublicBookLanguage.all,
            1,
          );
          expect(_gutenberg(page), isNotEmpty);
          for (final book in _gutenberg(page)) {
            expect(book.language, other.value);
            expect(book.title, isNotEmpty);
            expect(
              book.sourcePage,
              startsWith('https://www.gutenberg.org/ebooks/'),
            );
            expect(PublicBookDownload.acceptsSource(book.downloadUri), isTrue);
          }
        },
      );
    }
  }, skip: _withoutCore);

  group(
    'search, download, import and open',
    () {
      late Directory dir;
      late LibraryStore store;

      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        store = LibraryStore(prefs: await SharedPreferences.getInstance());
        dir = await Directory.systemTemp.createTemp('public_domain_flow_');
      });
      tearDown(() => dir.delete(recursive: true));

      Future<BookEntity> fetchAndImport(
        PublicBook book,
        List<int> bytes,
      ) async {
        final client = FakeHttpClient([
          FakeResponse(body: [bytes]),
        ]);
        final staged = await PublicBookDownload(
          createClient: () => client,
        ).download(uri: book.downloadUri, format: book.format, directory: dir);
        return importDownloadedPublicBook(
          store: store,
          download: staged,
          displayFilename: '${book.title}.${book.format.name}',
          cancellation: PublicBookCancellation(),
        );
      }

      test('a downloaded edition lands in the library once', () async {
        final epub = fakeEpub();
        final book = searchPublicBooks('alice', 'en').single;
        final imported = await fetchAndImport(book, epub);
        expect(store.books.map((b) => b.id), [imported.id]);
        expect(await File(imported.filePath).readAsBytes(), epub);
        final again = await fetchAndImport(book, epub);
        expect(again.id, imported.id);
        expect(store.books, hasLength(1));
      });

      testWidgets('search a recorded Portuguese work, download it and open it', (
        tester,
      ) async {
        BookEntity? opened;
        // Real I/O cannot finish inside the widget test's fake clock: download
        // and import the recorded edition first, then let the sheet pick it.
        final recorded = await tester.runAsync(() async {
          final page = await _recordedSearch().search(
            'machado de assis',
            PublicBookLanguage.pt,
            1,
          );
          final book = _gutenberg(page)
              .firstWhere((b) => b.title == 'Dom Casmurro');
          return (book, page, await fetchAndImport(book, fakeEpub()));
        });
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    opened = await showModalBottomSheet<BookEntity>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => PublicBookDiscoverySheet(
                        search: (_, _, _) async => recorded!.$2,
                        onPickFile: () {},
                        onDownload: (book) async {
                          expect(book.language, 'pt');
                          expect(book.sourcePage, recorded!.$1.sourcePage);
                          return recorded.$3;
                        },
                      ),
                    );
                  },
                  child: const Text('Open discovery'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open discovery'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'machado de assis');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        // The Câmara edition is listed first; the second is the Gutenberg record.
        expect(find.text('Dom Casmurro'), findsNWidgets(2));
        await tester.tap(find.text('Dom Casmurro').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Open book'));
        await tester.pumpAndSettle();
        expect(opened, isNotNull);
        expect(store.books.map((b) => b.id), [opened!.id]);
        expect(File(opened!.filePath).existsSync(), isTrue);
      });
    },
    // The EPUB acceptance policy is converter-core's: the flow needs the built library.
    skip: _withoutCore,
  );
}
