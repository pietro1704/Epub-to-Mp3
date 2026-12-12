import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/bookmark.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('adding a note inside a highlight updates that bookmark', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final store = container.read(bookmarkStoreProvider);
    final saved = store.addBookmark(
      bookId: 'book',
      chapterIndex: 0,
      chapterTitle: 'Chapter',
      startChar: 0,
      endChar: 12,
      selectedText: 'The lanterns',
      color: HighlightColor.blue,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: ReaderView(
              bookId: 'book',
              chapter: FulltextChapter(
                index: 0,
                name: 'Chapter',
                text: 'The lanterns were lit.',
                html: '<p>The lanterns were lit.</p>',
              ),
              spans: [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.widget<RichReaderSurface>(
      find.byType(RichReaderSurface),
    );
    surface.onAddNote!(const TextRange(start: 4, end: 12));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Light in the harbor');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final highlights = store.highlights('book');
    expect(highlights.map((entry) => entry.id), [saved.id]);
    expect(highlights.single.note, 'Light in the harbor');
    expect(highlights.single.color, HighlightColor.blue);
    expect(highlights.single.selectedText, 'The lanterns');
  });
}
