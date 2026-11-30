// Parity with the Apple reader (#1801): touching page text offers "Play from here", and
// listening starts at the beginning of the touched word.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/screens/pdf_reader_screen.dart';
import 'package:flutter_app/services/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

const _p1 = 'Primeira pagina com bastante texto para narrar aqui.';
const _p2 = 'Segunda pagina continua a historia com novas frases.';

void main() {
  setUpAll(FakeConverterCoreJson.install);

  late StreamController<PdfTextTouch> touches;
  ReaderListeningPosition? started;

  Future<void> pump(
    WidgetTester tester, {
    String firstPage = _p1,
    int skippedPages = 0,
  }) async {
    touches = StreamController<PdfTextTouch>.broadcast();
    addTearDown(touches.close);
    started = null;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final map = PdfReadingAudioMap(
      const [
        FulltextChapter(index: 1, text: _p1, sourcePath: 'page-1'),
        FulltextChapter(index: 2, text: _p2, sourcePath: 'page-2'),
      ],
      [firstPage, _p2],
      skippedPages: skippedPages,
    );
    await tester.pumpWidget(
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
          onListenFrom: (position) async => started = position,
          textTouches: touches.stream,
          viewerBuilder: (context, path, initialPage, onPageChanged) =>
              const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final longPress in [false, true]) {
    testWidgets(
      '${longPress ? 'long press' : 'tap'} inside a word plays from its start',
      (tester) async {
        await pump(tester);

        final inside = _p2.indexOf('historia') + 4;
        touches.add((
          page: 1,
          text: _p2,
          character: inside,
          longPress: longPress,
        ));
        await tester.pumpAndSettle();
        expect(started, isNull, reason: 'a touch alone must not start audio');

        await tester.tap(find.text('Play from here'));
        await tester.pumpAndSettle();

        expect(started?.chapterIndex, 1);
        expect(started?.textOffset, _p2.indexOf('historia'));
      },
    );
  }

  testWidgets('cancelling the action starts nothing', (tester) async {
    await pump(tester);

    touches.add((page: 0, text: _p1, character: 0, longPress: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(started, isNull);
    expect(find.text('Play from here'), findsNothing);
  });

  testWidgets('a PDF announces skipped pages once when starting to listen', (
    tester,
  ) async {
    await pump(tester, skippedPages: 2);
    final notice = lookupAppLocalizations(const Locale('en'))
        .pdfPagesSkipped(2);
    expect(find.text(notice), findsNothing);

    touches.add((page: 1, text: _p2, character: 0, longPress: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play from here'));
    await tester.pumpAndSettle();
    expect(started?.chapterIndex, 1);
    expect(find.text(notice), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('pdf-listen-button')));
    await tester.pumpAndSettle();
    expect(started?.chapterIndex, 0);
    expect(find.text(notice), findsNothing);
  });

  // The iPhone says why it cannot play; the page button must not do nothing.
  testWidgets('listening from a page the narration does not carry says why', (
    tester,
  ) async {
    await pump(tester, firstPage: 'Texto alheio que a narracao nao conhece.');

    await tester.tap(find.byKey(const ValueKey('pdf-listen-button')));
    await tester.pumpAndSettle();

    expect(started, isNull);
    final t = lookupAppLocalizations(const Locale('en'));
    expect(find.text(t.pdfAudioUnavailable), findsOneWidget);
  });

  test('a touch finds the character box that holds it', () {
    const boxes = [PdfRect(0, 10, 5, 0), PdfRect(5, 10, 10, 0)];

    expect(pdfCharacterAt(boxes, 7, 4), 1);
    expect(pdfCharacterAt(boxes, 20, 4), isNull);
  });
}
