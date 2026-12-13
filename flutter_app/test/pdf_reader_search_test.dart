import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reader_scope.dart';

// 16e parity (#1846): a PDF has search with next and previous arrows.
void main() {
  testWidgets('PDF search shows the first match and steps with next/previous', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final turned = <int>[];
    String? asked;

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'b',
            title: 'A PDF',
            filePath: '/tmp/search.pdf',
            prefs: prefs,
            loadDocument: () async {},
            viewerBuilder: (context, path, page, changed) => const SizedBox(),
            searchText: (query) async {
              asked = query;
              return const [
                PdfHighlight(1, 3, 6),
                PdfHighlight(1, 20, 23),
                PdfHighlight(4, 0, 3),
              ];
            },
            goToPage: (page) async => turned.add(page),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-tool-search')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('pdf-search-field')),
      'foo',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(asked, 'foo');
    expect(turned, [2]);
    expect(find.text('1 / 3'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pdf-search-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pdf-search-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pdf-search-next')));
    await tester.pumpAndSettle();
    expect(turned, [2, 2, 5, 2]);

    await tester.tap(find.byKey(const ValueKey('pdf-search-previous')));
    await tester.pumpAndSettle();
    expect(turned.last, 5);
    expect(find.text('3 / 3'), findsOneWidget);
  });
}
