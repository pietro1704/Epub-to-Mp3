import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reader_scope.dart';

// FLUTTER-PDF-NO-BACK-AFTER-RESTORE: a restored PDF is the root route, so the
// reader must own its Back button and Escape key.
void main() {
  Future<int> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var backs = 0;
    await tester.pumpWidget(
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
            loadDocument: () async {},
            onBack: () => backs++,
            viewerBuilder: (c, p, i, o) => const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return backs;
  }

  testWidgets('shows a Back button that calls onBack', (t) async {
    await pump(t);
    expect(find.byType(BackButton), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pump();
    final w = t.widget<PdfReaderScreen>(find.byType(PdfReaderScreen));
    expect(w.onBack, isNotNull);
  });

  testWidgets('Escape calls onBack', (t) async {
    var backs = 0;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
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
            loadDocument: () async {},
            onBack: () => backs++,
            viewerBuilder: (c, p, i, o) => const SizedBox(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(backs, 1);
  });
}
