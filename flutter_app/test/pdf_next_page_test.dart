import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reader_scope.dart';

// Next never moves past the last page (Linux showed "Page 3" blank in a 2-page PDF).
void main() {
  testWidgets('Next is disabled on the last page and goes nowhere', (t) async {
    SharedPreferences.setMockInitialValues({'reader.pdf.page.b': 2});
    final prefs = await SharedPreferences.getInstance();
    final went = <int>[];
    await t.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'b',
            title: 'A PDF',
            filePath: '/tmp/x.pdf',
            prefs: prefs,
            pageCount: 2,
            loadDocument: () async {},
            goToPage: (p) async => went.add(p),
            viewerBuilder: (c, p, i, o) => const SizedBox(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final next = find.widgetWithIcon(IconButton, Icons.chevron_right);
    expect(t.widget<IconButton>(next).onPressed, isNull);
    expect(went, isEmpty);
  });
}
