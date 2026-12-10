// Scrolling the rich reader (continuous layout) must not rebuild the surface or redo
// chapter-sized work per scroll event: highlight boxes are cached per geometry, the
// offset repaints the painters only, and the scalar offset is advanced incrementally.
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _paragraphs = List.generate(300, (i) => 'Esta é a frase número ${i + 1} do capítulo em HTML.');
final _text = _paragraphs.join('\n');
final _html = _paragraphs.map((p) => '<p>$p</p>').join();

void main() {
  testWidgets('a fling of 40 scroll events does O(1) surface work, not O(events)', (tester) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final start = _text.indexOf('frase número 3 do');
    final reported = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            height: 400,
            child: RichReaderSurface(
              chapter: FulltextChapter(index: 0, text: _text, html: _html),
              settings: settings,
              background: Colors.white,
              foreground: Colors.black,
              bodyStyle: const TextStyle(fontSize: 20, height: 1.6),
              headingStyle: const TextStyle(fontSize: 24),
              highlight: TextRange(start: start, end: start + 20),
              followNarration: false,
              onVisibleTextOffset: reported.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final controller = tester
        .widget<SingleChildScrollView>(find.byKey(const ValueKey('rich-reader-viewport')))
        .controller!;
    final builds = RichReaderSurface.debugBuilds;
    final boxes = ReaderDocumentGeometry.debugBoxesForCalls;
    final scanned = RichReaderSurface.debugScalarScanned;
    reported.clear();
    for (var i = 1; i <= 40; i++) {
      controller.jumpTo(i * 150.0);
      await tester.pump();
    }
    expect(reported.length, greaterThanOrEqualTo(40), reason: 'every scroll still reports its position');
    expect(RichReaderSurface.debugBuilds - builds, lessThanOrEqualTo(2), reason: 'no surface rebuild per scroll event');
    expect(ReaderDocumentGeometry.debugBoxesForCalls - boxes, lessThanOrEqualTo(4), reason: 'highlight boxes are cached');
    expect(
      RichReaderSurface.debugScalarScanned - scanned,
      lessThan(_text.length * 4),
      reason: 'the scalar offset advances from the previous one, not from the chapter start',
    );
  });
}
