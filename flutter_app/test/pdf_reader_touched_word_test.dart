// Parity with the Apple reader (#1801): touching page text offers "Play from here", and
// listening starts at the beginning of the touched word.

import 'dart:async';

import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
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
    String narrated = _p1,
  }) async {
    touches = StreamController<PdfTextTouch>.broadcast();
    addTearDown(touches.close);
    started = null;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final map = PdfReadingAudioMap(
      [
        FulltextChapter(index: 1, text: narrated, sourcePath: 'page-1'),
        const FulltextChapter(index: 2, text: _p2, sourcePath: 'page-2'),
      ],
      [firstPage, _p2],
      skippedPages: skippedPages,
    );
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
            onListenFrom: (position) async => started = position,
            textTouches: touches.stream,
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Pietro (2026-12-13): a plain tap only shows or hides the controls, as on the iPhone;
  // "Play from here" belongs to the long press alone.
  testWidgets('a tap on a word offers nothing', (tester) async {
    await pump(tester);
    touches.add((
      page: 1,
      text: _p2,
      character: _p2.indexOf('historia') + 4,
      longPress: false,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Play from here'), findsNothing);
  });

  testWidgets(
    'a tap in the viewer toggles the controls and never opens a menu',
    (tester) async {
      await pump(tester);
      final params = (tester.state(
        find.byType(PdfReaderScreen),
      ) as PdfViewerParamsSource).viewerParams;
      expect(find.byType(AppBar), findsNothing);
      const tap = PdfViewerGeneralTapHandlerDetails(
        localPosition: Offset(10, 10),
        documentPosition: Offset(10, 10),
        type: PdfViewerGeneralTapType.tap,
        tapOn: PdfViewerPart.nonSelectedText,
      );
      expect(
        params.onGeneralTap!(
          tester.element(find.byType(PdfReaderScreen)),
          PdfViewerController(),
          tap,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.text('Play from here'), findsNothing);
    },
  );

  for (final longPress in [true]) {
    testWidgets('long press inside a word plays from its start', (
      tester,
    ) async {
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
    });
  }

  // PDF-PLAY-FROM-HERE-WORD-ERROR: a name, punctuation or a quote next to the word must not
  // turn "Play from here" into an error; every word with text starts playback at its start.
  testWidgets(
    'every word of a page, names and punctuation included, plays from its start',
    (tester) async {
      const page =
          'Mariana Oyelaran-Smith disse: \u201cOl\u00e1, mundo!\u201d (rascunho) final; fim.';
      await pump(tester, firstPage: page, narrated: page);
      for (final word in RegExp(r'\S+').allMatches(page)) {
        for (final character in [word.start, word.end - 1]) {
          started = null;
          touches.add((
            page: 0,
            text: page,
            character: character,
            longPress: true,
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Play from here'));
          await tester.pumpAndSettle();
          expect(started, isNotNull, reason: word.group(0));
          // Playback may skip an opening quote, but never leaves the touched word.
          expect(
            started!.textOffset,
            inInclusiveRange(word.start, word.end - 1),
            reason: word.group(0),
          );
        }
      }
    },
  );

  testWidgets('cancelling the action starts nothing', (tester) async {
    await pump(tester);

    touches.add((page: 0, text: _p1, character: 0, longPress: true));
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

    await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
    await tester.pumpAndSettle();
    expect(started?.chapterIndex, 0);
    expect(find.text(notice), findsNothing);
  });

  // The iPhone says why it cannot play; the page button must not do nothing.
  testWidgets('listening from a page the narration does not carry says why', (
    tester,
  ) async {
    await pump(tester, firstPage: 'Texto alheio que a narracao nao conhece.');

    await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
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
