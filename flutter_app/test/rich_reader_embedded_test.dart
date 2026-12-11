// An embedded rich reader surface (continuous scroll across chapters) has no scroll view of
// its own: it takes the height of its text, lets the parent scroll, and reports that height.
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/embedded_reader_probe.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _paragraphs = List.generate(120, (i) => 'Esta é a frase número ${i + 1} do capítulo em HTML.');

void main() {
  testWidgets('embedded surface grows to its text and reports the height', (tester) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final heights = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 600,
              child: RichReaderSurface(
                embedded: true,
                onContentHeight: heights.add,
                chapter: FulltextChapter(
                  index: 0,
                  text: _paragraphs.join('\n'),
                  html: _paragraphs.map((p) => '<p>$p</p>').join(),
                ),
                settings: settings,
                background: Colors.white,
                foreground: Colors.black,
                bodyStyle: const TextStyle(fontSize: 20, height: 1.6),
                headingStyle: const TextStyle(fontSize: 24),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('rich-reader-viewport')), findsNothing);
    final size = tester.getSize(find.byType(RichReaderSurface));
    expect(size.height, greaterThan(2000));
    expect(heights, isNotEmpty);
    expect(heights.last, closeTo(size.height, 1));
  });

  testWidgets('the probe maps a text offset to a height and back', (tester) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final probe = EmbeddedReaderProbe();
    final text = _paragraphs.join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 600,
              child: RichReaderSurface(
                embedded: true,
                probe: probe,
                chapter: FulltextChapter(
                  index: 0,
                  text: text,
                  html: _paragraphs.map((p) => '<p>$p</p>').join(),
                ),
                settings: settings,
                background: Colors.white,
                foreground: Colors.black,
                bodyStyle: const TextStyle(fontSize: 20, height: 1.6),
                headingStyle: const TextStyle(fontSize: 24),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final start = text.indexOf('frase número 60 do');
    final y = probe.yOf(start);
    expect(y, isNotNull);
    expect(y!, greaterThan(1000));
    final back = probe.scalarAt(y + 2);
    expect(back, isNotNull);
    expect((back! - start).abs(), lessThan(60));
    expect(probe.yOf(text.indexOf('frase número 90 do'))!, greaterThan(y));
  });
}
