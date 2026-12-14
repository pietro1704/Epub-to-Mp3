import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/settings/reading_preferences_screen.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _container() async {
  SharedPreferences.setMockInitialValues({'readerTheme': 'light'});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('the page keeps its settings while the Aa menu is open and takes '
      'them when it closes', () async {
    final container = await _container();
    final applied = appliedReaderSettingsProvider('b');
    container.listen(applied, (_, _) {});
    expect(container.read(applied).readerTheme, ReaderTheme.light);

    container
        .read(readerAppearanceFrozenProvider.notifier)
        .state = snapshotReaderSettings(
      container.read(sharedPrefsProvider),
      'b',
      container.read(bookReadingOverridesProvider('b')),
    );
    await container
        .read(settingsProvider.notifier)
        .setReaderTheme(ReaderTheme.dark);
    expect(
      container.read(readerSettingsProvider('b')).readerTheme,
      ReaderTheme.dark,
    );
    expect(
      container.read(applied).readerTheme,
      ReaderTheme.light,
      reason: 'the page waits for OK',
    );

    container.read(readerAppearanceFrozenProvider.notifier).state = null;
    expect(container.read(applied).readerTheme, ReaderTheme.dark);
  });

  testWidgets('the Aa menu has an OK that closes it', (t) async {
    final container = await _container();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ReadingPreferencesScreen(bookId: 'b'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-appearance-ok')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reader-appearance-ok')));
    await t.pumpAndSettle();
    expect(find.byType(ReadingPreferencesScreen), findsNothing);
  });

  testWidgets('in the reader the page keeps its colours until OK, then fades '
      'out and back in', (t) async {
    final container = await _container();
    t.view.physicalSize = const Size(1000, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: InstantReaderView(
              fulltext: EbookFulltext.fromJson({
                'jobId': 'b',
                'bookTitle': 'Sample',
                'chapters': [
                  {'index': 0, 'name': 'One', 'text': 'Text.'},
                ],
              }),
              bookId: 'b',
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    double opacity() => t
        .widget<AnimatedOpacity>(find.byKey(const ValueKey('reader-page-fade')))
        .opacity;
    await t.tap(find.byKey(const ValueKey('reader-tool-appearance')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('reading-theme-dark')));
    await t.pumpAndSettle();
    expect(
      container.read(appliedReaderSettingsProvider('b')).readerTheme,
      ReaderTheme.light,
      reason: 'the page behind the menu does not move',
    );
    await t.tap(find.byKey(const ValueKey('reader-appearance-ok')));
    await t.pump(const Duration(milliseconds: 400));
    expect(opacity(), 0, reason: 'the text fades out first');
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(
      container.read(appliedReaderSettingsProvider('b')).readerTheme,
      ReaderTheme.dark,
    );
    expect(opacity(), 1, reason: 'and back in with the new settings');
  });
}
