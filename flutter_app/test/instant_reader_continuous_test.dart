// "Scrolling" opens the whole book as one scroll through the shared planner (real library).
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/continuous_book_body.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

EbookFulltext _book() => EbookFulltext.fromJson({
  'jobId': 'job',
  'bookTitle': 'Book',
  'bookAuthor': 'Author',
  'chapters': [
    for (var c = 0; c < 3; c++)
      {
        'index': c,
        'name': 'Chapter $c',
        'text': List.generate(30, (i) => 'Capítulo $c frase ${i + 1} do livro.').join('\n'),
        'html': List.generate(30, (i) => '<p>Capítulo $c frase ${i + 1} do livro.</p>').join(),
      },
  ],
});

Future<void> _open(WidgetTester tester, String layout) async {
  SharedPreferences.setMockInitialValues({'readerLayout': layout});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: SizedBox(width: 400, height: 800, child: Scaffold(body: InstantReaderView(fulltext: _book()))),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final library = Platform.environment['TTS_TEST_FFI_LIBRARY'];
  setUp(() {
    if (library != null) ConverterCoreJson.shared = ConverterCoreJson(DynamicLibrary.open(library));
  });
  tearDown(() => ConverterCoreJson.shared = null);

  testWidgets('the Scrolling layout mounts several chapters of the book in one scroll', (tester) async {
    await _open(tester, 'scrolling');
    expect(find.byType(ContinuousBookBody), findsOneWidget);
    expect(find.byType(RichReaderSurface).evaluate().length, greaterThan(1));
  }, skip: library == null);

  testWidgets('Scroll by chapter keeps one chapter at a time', (tester) async {
    await _open(tester, 'chapterScrolling');
    expect(find.byType(RichReaderSurface), findsOneWidget);
  }, skip: library == null);
}
