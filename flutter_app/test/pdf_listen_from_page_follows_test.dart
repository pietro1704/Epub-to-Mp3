// A listening the reader starts from the page on screen is followed, even when
// pages were turned by hand away from an earlier narration (as on the iPhone).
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

  testWidgets('a listening started from a page reached by hand is followed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final pages = [for (var i = 0; i < 5; i++) 'Synthetic page number $i.'];
    final text = pages.join('\n');
    final map = PdfReadingAudioMap([
      FulltextChapter(index: 1, text: text, sourcePath: 'page-1'),
    ], pages);
    final positions = StreamController<ReaderListeningPosition>.broadcast();
    addTearDown(positions.close);
    var shown = 0;
    bool? paired;
    ReaderListeningPosition? started;
    late ValueChanged<int> turnTo;
    await tester.pumpWidget(
      readerScope(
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
            onListenFrom: (position) async => started = position,
            onPairedChanged: (value) => paired = value,
            viewerBuilder: (context, path, page, onPageChanged) {
              shown = page;
              turnTo = onPageChanged;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> narrate(int page) async {
      positions.add(ReaderListeningPosition(0, text.indexOf(pages[page])));
      await tester.pumpAndSettle();
    }

    await narrate(1);
    expect(shown, 2);

    // The reader leaves the narration by hand and asks to listen from the page reached.
    turnTo(4);
    await tester.pumpAndSettle();
    expect(paired, isFalse);
    await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
    await tester.pumpAndSettle();
    expect(started, isNotNull);

    // The earlier narration may still report its page before the new one starts.
    await narrate(1);
    expect(
      shown,
      4,
      reason: 'the earlier narration does not pull the reader back',
    );

    positions.add(started!);
    await tester.pumpAndSettle();
    expect(shown, 4);
    expect(paired, isTrue);

    await narrate(4);
    expect(shown, 5, reason: 'the reader follows the listening it asked for');
    expect(paired, isTrue);
  });
}
