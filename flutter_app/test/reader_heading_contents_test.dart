import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('reopening a contents heading returns to its anchor', (t) async {
    SharedPreferences.setMockInitialValues({
      'readerLayout': ReaderLayout.scrolling.rawValue,
    });
    final prefs = await SharedPreferences.getInstance();
    const first = 'First heading';
    const second = 'Second heading';
    final intro = List.generate(30, (i) => 'Opening paragraph $i.');
    final ending = List.generate(50, (i) => 'Closing paragraph $i.');
    final text = [first, ...intro, second, ...ending].join('\n');
    final html = [
      '<h1>$first</h1>',
      for (final paragraph in intro) '<p>$paragraph</p>',
      '<h2>$second</h2>',
      for (final paragraph in ending) '<p>$paragraph</p>',
    ].join();
    final fulltext = EbookFulltext.fromJson({
      'jobId': 'heading-contents',
      'chapters': [
        {
          'index': 1,
          'name': 'Book with one chapter',
          'text': text,
          'html': html,
          'anchors': {
            'heading-1': 0,
            'heading-2': text.substring(0, text.indexOf(second)).runes.length,
          },
        },
      ],
      'toc': [
        {
          'title': first,
          'chapterIndex': 1,
          'fragment': 'heading-1',
          'children': [
            {'title': second, 'chapterIndex': 1, 'fragment': 'heading-2'},
          ],
        },
      ],
    });
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: InstantReaderView(fulltext: fulltext)),
        ),
      ),
    );
    await t.pumpAndSettle();

    Future<void> openHeading(String title) async {
      final contents = find.widgetWithIcon(IconButton, Icons.list);
      if (contents.evaluate().isEmpty) {
        await t.tap(find.byKey(const ValueKey('reader-overflow-menu')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('reader-menu-contents')));
      } else {
        await t.tap(contents);
      }
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, title));
      await t.pumpAndSettle();
    }

    double offset() => t
        .widget<SingleChildScrollView>(
          find.byKey(const ValueKey('rich-reader-viewport')),
        )
        .controller!
        .offset;

    expect(offset(), 0);
    await openHeading(second);
    final headingOffset = offset();
    expect(headingOffset, greaterThan(0));

    await t.drag(
      find.byKey(const ValueKey('rich-reader-viewport')),
      const Offset(0, -300),
    );
    await t.pumpAndSettle();
    expect(offset(), greaterThan(headingOffset));

    await openHeading(second);
    expect(offset(), closeTo(headingOffset, 1));
    await openHeading(first);
    expect(offset(), 0);
  });
}
