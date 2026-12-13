import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/screens/root_screen.dart';
import 'package:flutter_app/features/conversion/conversion_queue.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

// ignore_for_file: unused_import

/// Build the app with a real SharedPreferences to avoid async issues.
Future<void> _pumpLibrary(
  WidgetTester tester, {
  Map<String, Object> prefsData = const {},
  Locale locale = const Locale('en'),
  Widget home = const LibraryScreen(),
}) async {
  SharedPreferences.setMockInitialValues(prefsData);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('library uses compact phone columns and a denser tablet grid', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final books = List.generate(
      4,
      (i) => BookEntity(
        id: 'grid-$i',
        title: 'Book $i with a long title that wraps onto multiple lines',
        author: 'An author with a long name that needs truncation',
        filePath: '/tmp/grid-$i.epub',
        displayFilename: 'grid-$i.epub',
        addedAt: DateTime(2025, 1, 4 - i),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(320, 1200));
    await _pumpLibrary(
      tester,
      prefsData: {
        'library.books.v1': '[${books.map((book) => book.encode()).join(',')}]',
      },
    );

    for (final width in [320.0, 390.0, 768.0, 1440.0, 320.0]) {
      await tester.binding.setSurfaceSize(Size(width, 2400));
      await tester.pumpAndSettle();

      final cards = find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Card),
      );
      expect(cards, findsNWidgets(4));
      final rects = List.generate(4, (i) => tester.getRect(cards.at(i)));
      expect(rects[0].top, closeTo(rects[1].top, 0.01));
      if (width < 600) {
        expect(rects[2].top, closeTo(rects[3].top, 0.01));
        expect(rects[2].top, greaterThan(rects[0].bottom));
        expect(rects[0].left, closeTo(rects[2].left, 0.01));
        expect(rects[1].left, closeTo(rects[3].left, 0.01));
      } else {
        expect(rects[2].top, closeTo(rects[0].top, 0.01));
        expect(rects[2].left, greaterThan(rects[1].right));
      }
      expect(rects[1].left, greaterThan(rects[0].right));
      expect(rects[0].width, closeTo(rects[1].width, 0.01));
      expect(rects[0].left, greaterThanOrEqualTo(0));
      expect(rects[1].right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('empty library shows add-book prompt', (tester) async {
    await _pumpLibrary(tester);

    expect(find.text('Your library is empty'), findsOneWidget);
    expect(find.text('Add a book'), findsOneWidget);
  });

  testWidgets('library with persisted books renders grid cards', (
    tester,
  ) async {
    final book = BookEntity(
      id: 'abc123',
      title: 'Test Book',
      author: 'Author A',
      filePath: '/tmp/test.epub',
      displayFilename: 'test.epub',
      addedAt: DateTime(2025, 1, 1),
    );
    final json = '[${book.encode()}]';

    await _pumpLibrary(tester, prefsData: {'library.books.v1': json});

    expect(find.text('Test Book'), findsOneWidget);
    expect(find.text('Author A'), findsOneWidget);
  });

  testWidgets('sort button visible in app bar', (tester) async {
    final book = BookEntity(
      id: 'abc123',
      title: 'Test Book',
      author: 'Author',
      filePath: '/tmp/test.epub',
      displayFilename: 'test.epub',
      addedAt: DateTime(2025, 1, 1),
    );
    await _pumpLibrary(
      tester,
      prefsData: {'library.books.v1': '[${book.encode()}]'},
    );

    expect(find.byIcon(Icons.sort), findsOneWidget);
  });

  testWidgets('sort menu matches the iPhone options', (tester) async {
    final book = BookEntity(
      id: 'abc123',
      title: 'Test Book',
      author: 'Author',
      filePath: '/tmp/test.epub',
      displayFilename: 'test.epub',
      addedAt: DateTime(2025, 1, 1),
    );
    await _pumpLibrary(
      tester,
      prefsData: {'library.books.v1': '[${book.encode()}]'},
    );

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();

    expect(find.text('Recently read or played'), findsOneWidget);
    expect(find.text('Last opened'), findsOneWidget);
    expect(find.text('Title'), findsOneWidget);
    expect(find.text('Date added'), findsOneWidget);
  });

  testWidgets('Last opened orders by the last time a book was opened', (
    tester,
  ) async {
    BookEntity book(String id, DateTime opened) => BookEntity(
      id: id,
      title: 'Book $id',
      author: 'Author',
      filePath: '/tmp/$id.epub',
      displayFilename: '$id.epub',
      addedAt: DateTime(2025, 1, id == 'a' ? 2 : 1),
      lastOpenedAt: opened,
    );
    // Book a was added later, but book b was opened later.
    final a = book('a', DateTime(2025, 3, 1));
    final b = book('b', DateTime(2025, 4, 1));
    await _pumpLibrary(
      tester,
      prefsData: {'library.books.v1': '[${a.encode()},${b.encode()}]'},
    );
    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last opened'));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('Book b')).dy <
              tester.getTopLeft(find.text('Book a')).dy ||
          tester.getTopLeft(find.text('Book b')).dx <
              tester.getTopLeft(find.text('Book a')).dx,
      isTrue,
    );
  });

  testWidgets('title sort groups accented Latin titles and orders Spanish ñ', (
    tester,
  ) async {
    final books = [
      for (final title in ['Zebra', 'Água', 'Ñandú', 'Nube', 'Olivo'])
        BookEntity(
          id: title,
          title: title,
          filePath: '/tmp/fixture.epub',
          displayFilename: 'fixture.epub',
          addedAt: DateTime(2025),
        ),
    ];
    await _pumpLibrary(
      tester,
      locale: const Locale('es'),
      prefsData: {
        'library.sortMode.v1': 'title',
        'library.books.v1': '[${books.map((book) => book.encode()).join(',')}]',
      },
    );

    final titles = books.map((book) => book.title).toList()
      ..sort((a, b) {
        final left = tester.getTopLeft(find.text(a));
        final right = tester.getTopLeft(find.text(b));
        final row = left.dy.compareTo(right.dy);
        return row != 0 ? row : left.dx.compareTo(right.dx);
      });
    expect(titles, ['Água', 'Nube', 'Ñandú', 'Olivo', 'Zebra']);
  });

  testWidgets('empty library shows description text', (tester) async {
    await _pumpLibrary(tester);

    expect(
      find.text(
        'Tap + to import an EPUB or PDF, or share one from another app.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('long press on book card shows actions sheet', (tester) async {
    final book = BookEntity(
      id: 'abc123',
      title: 'My EPUB',
      author: null,
      filePath: '/tmp/my.epub',
      displayFilename: 'my.epub',
      addedAt: DateTime(2025, 6, 1),
    );
    final json = '[${book.encode()}]';

    await _pumpLibrary(tester, prefsData: {'library.books.v1': json});

    final title = find.text('My EPUB');
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(title.hitTestable(), findsOneWidget);
    await tester.longPress(title);
    await tester.pumpAndSettle();

    // Bottom sheet without tag editing (the iPhone has none) + Remove book
    expect(find.text('Edit Tags'), findsNothing);
    expect(find.text('Remove book'), findsOneWidget);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.linux,
    TargetPlatform.windows,
  ]) {
    testWidgets('book actions exclude and include a book on ${platform.name}', (
      tester,
    ) async {
      final previous = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = platform;
      FakeConverterCoreJson.install();
      addTearDown(() => ConverterCoreJson.shared = null);
      final book = BookEntity(
        id: 'backup-book',
        title: 'Backup book',
        filePath: '/tmp/backup.epub',
        displayFilename: 'backup.epub',
        addedAt: DateTime(2026, 12, 12),
      );
      await _pumpLibrary(
        tester,
        prefsData: {'library.books.v1': '[${book.encode()}]'},
      );
      final prefs = await SharedPreferences.getInstance();
      await tester.longPress(find.text('Backup book'));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Don't include in backup"));
      await tester.pumpAndSettle();
      expect(
        prefs.getString('library.books.v1'),
        contains('"excludedFromBackup":true'),
      );

      await tester.longPress(find.text('Backup book'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Include in backup'));
      await tester.pumpAndSettle();
      expect(
        prefs.getString('library.books.v1'),
        isNot(contains('excludedFromBackup')),
      );
      // Reset before the framework's invariant check, which runs ahead of tear-downs.
      debugDefaultTargetPlatformOverride = previous;
    });
  }

  testWidgets('Download all prepares the book on the Convert tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final book = BookEntity(
      id: 'abc123',
      title: 'My EPUB',
      filePath: '/tmp/my.epub',
      displayFilename: 'my.epub',
      addedAt: DateTime(2025, 6, 1),
    );
    await _pumpLibrary(
      tester,
      prefsData: {'library.books.v1': '[${book.encode()}]'},
      home: const RootScreen(),
    );
    await tester.longPress(find.text('My EPUB'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download entire book'));
    await tester.pumpAndSettle();
    final converter = tester.element(find.byType(ConvertScreen));
    final container = ProviderScope.containerOf(converter);
    expect(container.read(appDestinationProvider), AppDestination.conversion);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
    expect(find.text('my.epub'), findsOneWidget);
    expect(container.read(manualDownloadRequestProvider), isNull);
    expect(container.read(conversionQueueProvider).rows, isEmpty);
    expect(Navigator.of(converter).canPop(), isFalse);

    await tester.tap(find.byType(NavigationDestination).first);
    await tester.pumpAndSettle();
    expect(container.read(appDestinationProvider), AppDestination.library);
    expect(find.byType(ConvertScreen), findsNothing);
    expect(find.text('My EPUB'), findsOneWidget);
  });

  testWidgets(
    'filtered empty Library still offers Add a book and keeps the query',
    (tester) async {
      final book = BookEntity(
        id: 'abc123',
        title: 'My EPUB',
        filePath: '/tmp/my.epub',
        displayFilename: 'my.epub',
        addedAt: DateTime(2025, 6, 1),
      );
      await _pumpLibrary(
        tester,
        prefsData: {'library.books.v1': '[${book.encode()}]'},
      );
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();

      expect(find.text('No results'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add a book'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'zzz'), findsOneWidget);
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      'visible book actions offer no tag editor and dismiss cleanly in ${locale.languageCode}',
      (tester) async {
        final book = BookEntity(
          id: 'tag-book',
          title: 'Selected EPUB',
          author: 'Author',
          filePath: '/tmp/selected.epub',
          displayFilename: 'selected.epub',
          addedAt: DateTime(2025, 6, 1),
          tags: ['Original'],
        );
        final untouchedBook = BookEntity(
          id: 'other-book',
          title: 'Another EPUB',
          filePath: '/tmp/other.epub',
          displayFilename: 'other.epub',
          addedAt: DateTime(2025, 5, 1),
          tags: ['Other'],
        );
        await _pumpLibrary(
          tester,
          locale: locale,
          prefsData: {
            'library.books.v1': '[${book.encode()},${untouchedBook.encode()}]',
          },
        );
        final context = tester.element(find.byType(LibraryScreen));
        final labels = AppLocalizations.of(context)!;
        final container = ProviderScope.containerOf(context);
        final store = container.read(libraryStoreProvider);
        final before = store.books.map((item) => item.encode()).toList();

        Future<void> openActions() async {
          final title = find.text(book.title);
          await tester.ensureVisible(title);
          await tester.pumpAndSettle();
          expect(title.hitTestable(), findsOneWidget);
          await tester.longPress(title);
          await tester.pumpAndSettle();
          expect(find.text('Edit Tags'), findsNothing);
          expect(find.text(labels.removeFromLibrary), findsOneWidget);
        }

        await openActions();
        // Dismissing the action sheet must not open the reader or change books.
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();
        expect(find.text('Edit Tags'), findsNothing);
        expect(container.read(currentlyReadingBookIdProvider), isNull);

        expect(
          store.books.map((item) => item.encode()).toList(),
          equals(before),
        );
        expect(container.read(currentlyReadingBookIdProvider), isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
