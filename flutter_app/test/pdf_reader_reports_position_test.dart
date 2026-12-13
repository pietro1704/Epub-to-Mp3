import 'support/fake_converter_core_json.dart';
import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Apple parity: the PDF reader tells the host which chapter/offset it shows, so a Play on a NEW
// job starts there instead of replaying chapter 0.
void main() {
  setUpAll(FakeConverterCoreJson.install);
  testWidgets('the PDF reader reports the position of the page on screen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'reader.pdf.page.book-a': 2});
    final prefs = await SharedPreferences.getInstance();
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    const p2 = 'Segunda pagina continua a historia com novas frases.';
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
      [p1, p2],
    );
    final reported = <ReaderListeningPosition?>[];
    void Function(int)? turn;

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'book-a',
            title: 'A PDF',
            filePath: '/tmp/initial.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async => map,
            onListeningPosition: reported.add,
            viewerBuilder: (context, path, initialPage, onPageChanged) {
              turn = onPageChanged;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(reported.last?.chapterIndex, 0);
    expect(reported.last?.textOffset, p1.length + 1);

    turn!(1);
    await tester.pumpAndSettle();
    expect(reported.last?.chapterIndex, 0);
    expect(reported.last?.textOffset, 0);
  });
}
