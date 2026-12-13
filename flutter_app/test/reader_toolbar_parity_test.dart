import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/reader/reader_toc_rows.dart';
import 'package:flutter_app/features/reader/reader_toolbar.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(
  WidgetTester t,
  Widget Function(SharedPreferences) home,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home(prefs),
      ),
    ),
  );
  await t.pumpAndSettle();
}

List<String> _bar(WidgetTester t) => [
  for (final w in t.widgetList<IconButton>(find.byType(IconButton)))
    if (w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('reader-'))
      (w.key! as ValueKey<String>).value,
];

void main() {
  testWidgets('EPUB and PDF show the same top bar: same buttons, same order', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await _pump(
      t,
      (_) => Scaffold(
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
    );
    final epub = _bar(t);
    expect(find.byType(ReaderToolbar), findsOneWidget);
    await _pump(
      t,
      (prefs) => PdfReaderScreen(
        bookId: 'b',
        title: 'A PDF',
        filePath: '/tmp/x.pdf',
        prefs: prefs,
        loadDocument: () async {},
        loadContents: () async => const [
          PdfContentsRow(title: 'One', level: 0, page: 1),
        ],
        viewerBuilder: (context, path, page, onPageChanged) => const SizedBox(),
      ),
    );
    expect(find.byType(ReaderToolbar), findsOneWidget);
    expect(epub, isNotEmpty);
    expect(_bar(t), epub);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
    testWidgets(
      'on $platform every reader action sits at the right of the top bar',
      (t) async {
        debugDefaultTargetPlatformOverride = platform;
        await _pump(
          t,
          (_) => Scaffold(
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
        );
        final bar = t.getRect(find.byType(ReaderToolbar));
        final title = t.getRect(find.text('Sample').first);
        final actions = _bar(t);
        expect(
          actions,
          containsAll([
            'reader-tool-appearance',
            'reader-tool-contents',
            'reader-tool-search',
          ]),
        );
        for (final key in actions) {
          final r = t.getRect(find.byKey(ValueKey(key)));
          expect(r.left, greaterThanOrEqualTo(title.right), reason: key);
          expect(r.right, lessThanOrEqualTo(bar.right), reason: key);
        }
        expect(
          bar.right - t.getRect(find.byKey(ValueKey(actions.last))).right,
          lessThan(120),
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
