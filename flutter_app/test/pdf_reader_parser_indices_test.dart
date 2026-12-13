// The Rust PDF parser numbers chapters from 1, while every listening position (audio queue,
// reader taps) carries the chapter's place in the book's list. The PDF reader must use the place.

import 'dart:async';

import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

const _p1 = 'Primeira pagina com bastante texto para narrar aqui.';
const _p2 = 'Segunda pagina continua a historia com novas frases.';

void main() {
  setUpAll(FakeConverterCoreJson.install);

  PdfReadingAudioMap parsed() => PdfReadingAudioMap(
    const [
      FulltextChapter(index: 1, text: _p1, sourcePath: 'page-1'),
      FulltextChapter(index: 2, text: _p2, sourcePath: 'page-2'),
    ],
    [_p1, _p2],
  );

  Future<void> pump(
    WidgetTester tester, {
    Stream<ReaderListeningPosition>? narration,
    Future<void> Function(ReaderListeningPosition)? onListenFrom,
    int page = 1,
  }) async {
    SharedPreferences.setMockInitialValues({'reader.pdf.page.book-a': page});
    final prefs = await SharedPreferences.getInstance();
    final map = parsed();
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
            followNarration: narration,
            onListenFrom: onListenFrom,
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                Text('page:$initialPage'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('narration of the second chapter shows the second page', (
    tester,
  ) async {
    final narration = StreamController<ReaderListeningPosition>();
    addTearDown(narration.close);
    await pump(tester, narration: narration.stream);

    narration.add(ReaderListeningPosition(1, 5));
    await tester.pumpAndSettle();

    expect(find.text('page:2'), findsOneWidget);
  });

  testWidgets('listening from the first page starts the first chapter', (
    tester,
  ) async {
    ReaderListeningPosition? started;
    await pump(tester, onListenFrom: (position) async => started = position);

    await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
    await tester.pumpAndSettle();

    expect(started?.chapterIndex, 0);
  });
}
