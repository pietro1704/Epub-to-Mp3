// FOLLOW-NO-FORCED-RETURN-RESUME-BUTTON-20261201: a manual page turn pauses
// following until the reader asks to go back.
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

void main() {
  setUp(FakeConverterCoreJson.install);

  testWidgets('a manual page turn stays until following is resumed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final pages = [for (var i = 0; i < 4; i++) 'Synthetic page number $i.'];
    final text = pages.join('\n');
    final map = PdfReadingAudioMap([
      FulltextChapter(index: 1, text: text, sourcePath: 'page-1'),
    ], pages);
    final positions = StreamController<ReaderListeningPosition>.broadcast();
    addTearDown(positions.close);
    var shown = 0;
    var request = 0;
    bool? paired;
    late ValueChanged<int> turnTo;
    Widget screen() => readerScope(
      prefs,
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PdfReaderScreen(
          bookId: 'pdf',
          title: 'Narration',
          filePath: '/tmp/book.pdf',
          prefs: prefs,
          loadDocument: () async {},
          loadNarration: () async => map,
          followNarration: positions.stream,
          narrationPairRequest: () => request,
          onPairedChanged: (value) => paired = value,
          viewerBuilder: (context, path, page, onPageChanged) {
            shown = page;
            turnTo = onPageChanged;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    Future<void> narrate(int page) async {
      positions.add(ReaderListeningPosition(0, text.indexOf(pages[page])));
      await tester.pumpAndSettle();
    }

    await narrate(1);
    expect(shown, 2);
    expect(paired, isTrue);

    turnTo(1);
    await tester.pumpAndSettle();
    expect(paired, isFalse);
    await narrate(2);
    expect(shown, 1);

    request++;
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(shown, 3);
    expect(paired, isTrue);
    await narrate(3);
    expect(shown, 4);
  });
}
