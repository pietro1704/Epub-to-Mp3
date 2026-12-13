import 'dart:io';

import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Parity with Apple #1925: a scanned page has no text layer, its words are in the OCR sidecar.
void main() {
  test('an OCR hit carries the match range so the word can be highlighted', () {
    final dir = Directory.systemTemp.createTempSync('pdf_ocr_hits');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pdf = '${dir.path}/scan.pdf';
    File('$pdf.ocr.json')
        .writeAsStringSync('{"pages": {"3": "A zebra met another Zebra."}}');
    final hits = pdfOcrSearchHits(pdf, 'ZEBRA');
    expect(
      [for (final h in hits) (h.page, h.start, h.end)],
      [(2, 2, 7), (2, 20, 25)],
    );
  });

  testWidgets('PDF search finds text that only OCR read', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('pdf_ocr_search');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pdf = '${dir.path}/scan.pdf';
    File('$pdf.ocr.json').writeAsStringSync(
      '{"pages": {"3": "A zebra crossed the scanned page.", "5": "Other"}}',
    );
    final turned = <int>[];

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'b',
            title: 'Scan',
            filePath: pdf,
            prefs: prefs,
            loadDocument: () async {},
            viewerBuilder: (context, path, page, changed) => const SizedBox(),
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
      'ZEBRA',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(turned, [3]);
    expect(find.text('1 / 1'), findsOneWidget);
  });
}
