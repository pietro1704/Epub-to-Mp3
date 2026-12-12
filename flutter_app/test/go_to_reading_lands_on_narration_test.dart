// "Go to reading" must show the narrated sentence, whatever sits above it on the page.
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

const _target = 'Frase alvo narrada agora.';
const _pixel =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

final _blocks = [
  for (var i = 0; i < 30; i++) ...[
    '<p>Paragrafo numero $i antes do alvo.</p>',
    if (i % 5 == 0) '<p><img src="$_pixel" width="200" height="300"/></p>',
    if (i % 7 == 0) '<ul><li>Item um de $i</li><li>Item dois de $i</li></ul>',
    if (i % 11 == 0)
      '<table><tr><td>Celula alfa $i</td><td>Celula beta $i</td></tr></table>',
  ],
  '<p>$_target</p>',
  for (var i = 0; i < 30; i++) '<p>Paragrafo numero $i depois do alvo.</p>',
];

String get _html => _blocks.join();
String get _text => _html
    .replaceAll(RegExp(r'</(p|li|td|tr)>'), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll(RegExp(r'\n+'), '\n')
    .trim();

Future<void> _run(WidgetTester tester, {required bool follow}) async {
  tester.view.physicalSize = const Size(600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    'readerAutoScroll': follow,
    'readerLayout': 'paginated',
  });
  final prefs = await SharedPreferences.getInstance();
  final player = FakeAudioPlayerService()..currentBookId = 'book';
  final fulltext = EbookFulltext(
    jobId: 'book',
    chapters: [FulltextChapter(index: 0, text: _text, html: _html)],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: InstantReaderView(
          fulltext: fulltext,
          bookId: 'book',
          player: player,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await player.setQueue([
    ChapterProgress(
      index: 0,
      status: 'done',
      textOffset: _text.indexOf(_target),
    ),
  ]);
  await player.play();
  await player.pause();
  await tester.pumpAndSettle();

  // What the full player's "Go to reading" button does.
  final container = ProviderScope.containerOf(
    tester.element(find.byType(InstantReaderView)),
  );
  container.read(readerPairRequestProvider.notifier).state++;
  container.read(readerPlaybackJumpProvider.notifier).state = (
    bookId: 'book',
    chapterIndex: 0,
  );
  await tester.pumpAndSettle();

  final viewport = tester.getRect(
    find.byKey(const ValueKey('rich-reader-viewport')),
  );
  final sentence = tester.getRect(
    find.textContaining(_target, findRichText: true).last,
  );
  expect(sentence.top, greaterThanOrEqualTo(viewport.top - 1));
  expect(sentence.bottom, lessThanOrEqualTo(viewport.bottom + 1));
}

void main() {
  setUp(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });
  tearDown(() => ConverterCoreJson.shared = null);

  for (final follow in [true, false]) {
    testWidgets('Go to reading shows the narrated sentence (follow: $follow)', (
      tester,
    ) async {
      await _run(tester, follow: follow);
    });
  }
}
