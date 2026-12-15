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

/// Recorded Gutendex responses (test/fixtures/gutendex, one real page per
/// language and author query). CI never touches the network;
/// public_domain_live_test.dart checks the real site.
const _recordedQueries = {
  'machado de assis': 'pt',
  'mark twain': 'en',
  'victor hugo': 'fr',
  'goethe': 'de',
  'cervantes': 'es',
};

PublicBookSearch _recordedSearch({List<Uri>? requests}) => PublicBookSearch(
  fetch: (uri) async {
    requests?.add(uri);
    expect(uri.host, 'gutendex.com');
    expect(uri.queryParameters['copyright'], 'false');
    final file = _recordedQueries[uri.queryParameters['search']]!;
    return File('test/fixtures/gutendex/$file.json').readAsStringSync();
  },
);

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

  group('recorded Gutendex pages', () {
    test(
      'Brazilian works: pt filter returns Machado de Assis in Portuguese',
      () async {
        final requests = <Uri>[];
        final page = await _recordedSearch(requests: requests)
            .search('machado de assis', PublicBookLanguage.pt, 1);
        expect(requests.single.queryParameters['languages'], 'pt');
        final titles = page.books.map((b) => b.title);
        expect(titles, contains('Dom Casmurro'));
        expect(titles, contains('Papeis Avulsos'));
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
      expect(page.hasMore, isTrue);
      expect(
        _gutenberg(page).map((b) => b.title),
        contains('Adventures of Huckleberry Finn'),
      );
      for (final book in _gutenberg(page)) {
        expect(book.language, 'en');
        expect(book.format, PublicBookFormat.epub);
      }
    });

    for (final other in {
      'victor hugo': 'fr',
      'goethe': 'de',
      'cervantes': 'es',
    }.entries) {
      test(
        'other languages (${other.value}): the all filter lists them',
        () async {
          final requests = <Uri>[];
          final page = await _recordedSearch(requests: requests)
              .search(other.key, PublicBookLanguage.all, 1);
          expect(
            requests.single.queryParameters.containsKey('languages'),
            isFalse,
          );
          expect(_gutenberg(page), isNotEmpty);
          for (final book in _gutenberg(page)) {
            // A bilingual edition (for example en+fr) keeps its first language.
            if (book.title == 'La Légende des Siècles') continue;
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
  });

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
          return (book, await fetchAndImport(book, fakeEpub()));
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
                        search: _recordedSearch().search,
                        onPickFile: () {},
                        onDownload: (book) async {
                          expect(book.language, 'pt');
                          expect(book.sourcePage, recorded!.$1.sourcePage);
                          return recorded.$2;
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
    skip: ConverterCoreJson.available
        ? null
        : 'needs the converter library (EPUB2MP3_CONVERTER_FFI)',
  );
}
