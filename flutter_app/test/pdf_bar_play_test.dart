import 'support/fake_converter_core_json.dart';
import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// IOS-PDF-BAR-PLAY-RESTARTS: with the audio on the visible page, the bar's
// Play pauses it when playing and resumes it when paused; it never restarts.
void main() {
  setUpAll(FakeConverterCoreJson.install);
  const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
  const p2 = 'Segunda pagina continua a historia com novas frases.';

  Future<({List<ReaderListeningPosition> started, List<String> calls})> run(
    WidgetTester tester, {
    required bool playing,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
      [p1, p2],
    );
    final started = <ReaderListeningPosition>[];
    final calls = <String>[];
    PdfPausedAudio audio() =>
        (position: ReaderListeningPosition(0, 4), time: '0:10');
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
            onListenFrom: (position) async => started.add(position),
            pausedAudio: () async => playing ? null : audio(),
            playingAudio: () async => playing ? audio() : null,
            resumeAudio: () async => calls.add('resume'),
            pauseAudio: () async => calls.add('pause'),
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
    await tester.pumpAndSettle();
    return (started: started, calls: calls);
  }

  testWidgets('Play with the audio playing on this page pauses it', (t) async {
    final r = await run(t, playing: true);
    expect(r.calls, ['pause']);
    expect(r.started, isEmpty);
  });

  testWidgets('Play with the audio paused on this page resumes it', (t) async {
    final r = await run(t, playing: false);
    expect(r.calls, ['resume']);
    expect(r.started, isEmpty);
  });
}
