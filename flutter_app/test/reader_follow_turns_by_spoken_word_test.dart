// IOS-FOLLOW-TURNS-PAGE-TOO-EARLY-20261201 parity: with a word position, a
// sentence crossing two pages keeps the page until a word of the next one is spoken.
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'support/fake_converter_core_json.dart';

final _words = List.generate(300, (i) => 'palavra$i');
final _text = _words.join(' ');

TextRange _word(int i) {
  final start = _text.indexOf('palavra$i ');
  return TextRange(start: start, end: start + 'palavra$i'.length);
}

void main() {
  // Sentences and follow-narration page turns come from converter-core.
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  testWidgets('the page turns at the first spoken word of the next page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final highlight = ValueNotifier<TextRange?>(null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 600,
              height: 400,
              child: ValueListenableBuilder<TextRange?>(
                valueListenable: highlight,
                builder: (_, range, _) => RichReaderSurface(
                  chapter: FulltextChapter(
                    index: 0,
                    text: _text,
                    html: '<p>$_text</p>',
                  ),
                  settings: settings,
                  background: Colors.white,
                  foreground: Colors.black,
                  bodyStyle: const TextStyle(fontSize: 20, height: 1.6),
                  headingStyle: const TextStyle(fontSize: 24),
                  highlight: range,
                  followNarration: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<SingleChildScrollView>(
          find.byKey(const ValueKey('rich-reader-viewport')),
        )
        .controller!;

    final turns = <int>[];
    for (var i = 0; i < 200; i++) {
      final before = scroll.offset;
      highlight.value = _word(i);
      await tester.pumpAndSettle();
      if (scroll.offset != before) turns.add(i);
    }

    expect(turns, isNotEmpty);
    // The word that turned the page is the first one that was off the old page:
    // going back one word returns to the previous page.
    highlight.value = _word(turns.first);
    await tester.pumpAndSettle();
    final next = scroll.offset;
    highlight.value = _word(turns.first - 1);
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(next));
  });
}
