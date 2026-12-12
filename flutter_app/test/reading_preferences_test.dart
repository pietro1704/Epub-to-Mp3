import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/settings/reading_preferences_screen.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(ProviderContainer, SharedPreferences)> _container({
  Map<String, Object> seed = const {},
}) async {
  SharedPreferences.setMockInitialValues(seed);
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return (container, prefs);
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  String? bookId,
  Locale? locale,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ReadingPreferencesScreen(bookId: bookId),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  largerSizes();
  group('per-book reading overrides', () {
    test(
      'a book without an override reads the default for every book',
      () async {
        final (container, _) = await _container(
          seed: {'readerTheme': 'dark', 'readerFontSize': 4},
        );
        final settings = container.read(readerSettingsProvider('book-a'));
        expect(settings.readerTheme, ReaderTheme.dark);
        expect(settings.readerFontSize, 4);
      },
    );

    test(
      'an override applies only to its book and leaves the default alone',
      () async {
        final (container, prefs) = await _container(
          seed: {'readerTheme': 'dark'},
        );
        await container
            .read(bookReadingOverridesProvider('book-a').notifier)
            .update(
              (o) => o.copyWith(theme: ReaderTheme.sepia, audioRate: 1.5),
            );
        final a = container.read(readerSettingsProvider('book-a'));
        final b = container.read(readerSettingsProvider('book-b'));
        expect(a.readerTheme, ReaderTheme.sepia);
        expect(a.audioRate, 1.5);
        expect(
          b.readerTheme,
          ReaderTheme.dark,
          reason: 'other books keep the default',
        );
        expect(
          AppSettings(prefs).readerTheme,
          ReaderTheme.dark,
          reason: 'the global default is untouched',
        );
      },
    );

    test('Use the default clears the book override', () async {
      final (container, _) = await _container();
      final notifier = container.read(
        bookReadingOverridesProvider('book-a').notifier,
      );
      await notifier.update(
        (o) => o.copyWith(fontSize: 4, layout: ReaderLayout.scrolling),
      );
      expect(
        container.read(readerSettingsProvider('book-a')).readerFontSize,
        4,
      );
      await notifier.clear();
      expect(
        container.read(bookReadingOverridesProvider('book-a')).isEmpty,
        isTrue,
      );
      expect(
        container.read(readerSettingsProvider('book-a')).readerFontSize,
        AppSettings(await SharedPreferences.getInstance()).readerFontSize,
      );
    });

    test('overrides survive a restart (persisted per book)', () async {
      final (container, prefs) = await _container();
      await container
          .read(bookReadingOverridesProvider('book-a').notifier)
          .update((o) => o.copyWith(lineSpacing: 12));
      final again = ProviderContainer(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(again.dispose);
      expect(
        again.read(readerSettingsProvider('book-a')).readerLineSpacing,
        12,
      );
    });
  });

  group('the single reading preferences screen', () {
    testWidgets(
      'theme and font names use the Apple wording of the app language',
      (tester) async {
        final (container, _) = await _container();
        await _pump(tester, container, locale: const Locale('pt'));
        for (final name in [
          'Claro',
          'Sépia',
          'Pergaminho',
          'Papel',
          'Escuro',
        ]) {
          expect(find.text(name), findsOneWidget, reason: name);
        }
        for (final name in [
          'Light',
          'Parchment',
          'Paper',
          'Dark',
          'Serif',
          'Sans',
        ]) {
          expect(find.text(name), findsNothing, reason: name);
        }
        await _pump(tester, container, locale: const Locale('es'));
        for (final name in ['Claro', 'Pergamino', 'Papel', 'Oscuro']) {
          expect(find.text(name), findsOneWidget, reason: name);
        }
      },
    );

    testWidgets('the font catalog previews choices and can use the book font', (
      tester,
    ) async {
      final (container, _) = await _container(
        seed: {'readerFontFamily': 'serif'},
      );
      await _pump(
        tester,
        container,
        bookId: 'book-a',
        locale: const Locale('pt'),
      );

      await tester.tap(find.text('Família'));
      await tester.pumpAndSettle();
      expect(find.text('Sem serifa'), findsOneWidget);
      expect(
        find.text('Aa Bb Cc — ação, coração, português'),
        findsNWidgets(3),
      );
      await tester.tap(find.text('Usar fonte do livro'));
      await tester.pumpAndSettle();

      expect(find.text('Usar fonte do livro'), findsOneWidget);
      expect(
        container
            .read(readerSettingsProvider('book-a'))
            .readerOverrideFontFamily,
        isFalse,
      );
      expect(
        container
            .read(readerSettingsProvider('book-b'))
            .readerOverrideFontFamily,
        isTrue,
      );
    });

    testWidgets('opened from Settings it edits the default for all books', (
      tester,
    ) async {
      final (container, prefs) = await _container();
      await _pump(tester, container);
      expect(find.text('Default for all books'), findsWidgets);
      expect(
        find.text('Narration speed'),
        findsNothing,
        reason: 'the iPhone keeps speed in the player, not in reading preferences',
      );
      expect(
        find.byKey(const ValueKey('reading-book-scope')),
        findsNothing,
        reason: 'no book: no per-book mode',
      );
      await tester.tap(find.byKey(const ValueKey('reading-theme-dark')));
      await tester.pumpAndSettle();
      expect(AppSettings(prefs).readerTheme, ReaderTheme.dark);
    });

    testWidgets('default reading settings omit the separate typography reset', (
      tester,
    ) async {
      final (container, _) = await _container();
      await _pump(tester, container, locale: const Locale('pt'));
      expect(find.text('Tipografia original do livro'), findsNothing);
    });

    testWidgets(
      'opened from a book the mode is explicit at the top and edits only that book',
      (tester) async {
        final (container, prefs) = await _container();
        await _pump(tester, container, bookId: 'book-a');
        expect(find.byKey(const ValueKey('reading-book-scope')), findsOneWidget);
        expect(
          find.text('Only this book'),
          findsWidgets,
          reason: 'a book opens in its own mode (Apple wording)',
        );
        await tester.tap(find.byKey(const ValueKey('reading-theme-sepia')));
        await tester.pumpAndSettle();
        expect(
          container.read(readerSettingsProvider('book-a')).readerTheme,
          ReaderTheme.sepia,
        );
        expect(
          AppSettings(prefs).readerTheme,
          isNot(ReaderTheme.sepia),
          reason: 'the default stays',
        );
      },
    );

    testWidgets('each mode says in Apple wording whom the changes apply to', (
      tester,
    ) async {
      final (container, _) = await _container();
      await _pump(tester, container, bookId: 'book-a');
      expect(
        find.text(
          'Changes apply only to this book. Turn off to use the default again.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('reading-book-scope')));
      await tester.pumpAndSettle();
      expect(
        find.text('Changes apply to every book without settings of its own.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'turning the scope off clears appearance and retains narration speed',
      (tester) async {
        final (container, _) = await _container();
        await _pump(tester, container, bookId: 'book-a');
        final overrides = container.read(
          bookReadingOverridesProvider('book-a').notifier,
        );
        await overrides.update((o) => o.copyWith(audioRate: 1.5));
        await tester.tap(find.byKey(const ValueKey('reading-theme-sepia')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reading-book-scope')));
        await tester.pumpAndSettle();
        expect(
          container.read(bookReadingOverridesProvider('book-a')).toJson(),
          {'audioRate': 1.5},
        );
      },
    );

    testWidgets(
      'turning off the scope switch follows defaults only for that book',
      (tester) async {
        final (container, prefs) = await _container();
        await _pump(tester, container, bookId: 'book-a');
        final scope = find.byKey(const ValueKey('reading-book-scope'));
        expect(tester.widget<SwitchListTile>(scope).value, isTrue);
        expect(
          find.text('Use these settings only for this book'),
          findsOneWidget,
        );
        await tester.tap(find.text('Use these settings only for this book'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        final (reopened, _) = await _container(
          seed: {for (final k in prefs.getKeys()) k: prefs.get(k)!},
        );
        await _pump(tester, reopened, bookId: 'book-a');
        expect(tester.widget<SwitchListTile>(scope).value, isFalse);
        await tester.tap(find.byKey(const ValueKey('reading-theme-dark')));
        await tester.pumpAndSettle();
        expect(
          reopened.read(bookReadingOverridesProvider('book-a')).isEmpty,
          isTrue,
          reason: 'still editing the default',
        );
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, reopened, bookId: 'book-b');
        expect(tester.widget<SwitchListTile>(scope).value, isTrue);
      },
    );

    testWidgets(
      'switching the mode to default edits the default even from a book',
      (tester) async {
        final (container, prefs) = await _container();
        await _pump(tester, container, bookId: 'book-a');
        await tester.tap(find.byKey(const ValueKey('reading-book-scope')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reading-theme-dark')));
        await tester.pumpAndSettle();
        expect(AppSettings(prefs).readerTheme, ReaderTheme.dark);
        expect(
          container.read(bookReadingOverridesProvider('book-a')).isEmpty,
          isTrue,
        );
      },
    );
  });

  // A8 parity (dd9aab403): the panel showed the auto-scroll switch under
  // Layout. The 16e ReaderSettingsScreenController.swift:14-17,123-134 shows
  // "Follow spoken text" (readerAudioTrackingEnabled) under a Playback header;
  // auto-scroll stays a separate Settings row (ReaderSettingsRows.swift:53).
  testWidgets(
    'the appearance panel carries the follow-spoken-text switch under Playback, a global setting even when opened from a book',
    (tester) async {
      final (container, prefs) = await _container();
      await _pump(tester, container, bookId: 'book-1');
      final toggle = find.byKey(const ValueKey('reader-audio-tracking'));
      await tester.scrollUntilVisible(
        toggle,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Playback'), findsOneWidget);
      expect(find.text('Follow spoken text'), findsOneWidget);
      expect(find.text('Auto-scroll'), findsNothing);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.getBool('readerAudioTracking'), isFalse);
      expect(prefs.getBool('readerAutoScroll'), isNull);
    },
  );

  // A8 parity: "Show page numbers" was missing in the book's own mode and came
  // after alignment. The 16e paginated layout rows are mode, page turn, page
  // numbers, alignment, line spacing, margin (ReaderSettingsScreenController.swift:251-273).
  testWidgets(
    'paginated mode lists page numbers after page turn and before alignment, in both scopes',
    (tester) async {
      for (final bookId in <String?>['book-1', null]) {
        final (container, prefs) = await _container(
          seed: {'readerLayout': 'paginated'},
        );
        await _pump(tester, container, bookId: bookId);
        final toggle = find.byKey(const ValueKey('reader-show-page-numbers'));
        await tester.scrollUntilVisible(
          toggle,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final turn = tester.getTopLeft(
          find.byKey(const ValueKey('reader-page-turn-style')),
        );
        final numbers = tester.getTopLeft(toggle);
        final alignment = tester.getTopLeft(find.text('Justified'));
        final spacing = tester.getTopLeft(find.text('Line spacing'));
        expect(turn.dy, lessThan(numbers.dy), reason: '$bookId');
        expect(numbers.dy, lessThan(alignment.dy), reason: '$bookId');
        expect(alignment.dy, lessThan(spacing.dy), reason: '$bookId');
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(prefs.getBool('readerShowPageNumbers'), isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  test('follow spoken text defaults on and is separate from auto-scroll', () async {
    final (container, prefs) = await _container();
    final settings = container.read(settingsProvider);
    expect(settings.readerAudioTracking, isTrue);
    await container.read(settingsProvider.notifier).setReaderAudioTracking(false);
    expect(container.read(settingsProvider).readerAudioTracking, isFalse);
    expect(container.read(settingsProvider).readerAutoScroll, isTrue);
    expect(prefs.getBool('readerAudioTracking'), isFalse);
  });

  testWidgets('the reader Aa opens the screen for that book, in its own mode', (
    tester,
  ) async {
    final (container, _) = await _container();
    final book = EbookFulltext.fromJson({
      'jobId': 'aa',
      'chapters': [
        {'index': 0, 'name': 'One', 'text': 'Era o primeiro dia das férias.'},
      ],
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: InstantReaderView(fulltext: book, bookId: 'book-a'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.text_format));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reading-book-scope')), findsOneWidget);
    final scope = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('reading-book-scope')),
    );
    expect(
      scope.value,
      isTrue,
      reason: 'from a book the screen opens in its own mode',
    );
  });
}

void largerSizes() {
  testWidgets(
    'the size control reaches the larger steps and stops at the last',
    (tester) async {
      final (container, _) = await _container(seed: {'readerFontSize': 4});
      await _pump(tester, container);
      final more = find.byIcon(Icons.text_increase);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('32 pt'), findsOneWidget);
      for (final pt in ['36', '42', '48']) {
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.text('$pt pt'), findsOneWidget);
      }
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.text_increase),
            )
            .onPressed,
        isNull,
      );
      expect(container.read(settingsProvider).readerFontSize, 8);
    },
  );
}
