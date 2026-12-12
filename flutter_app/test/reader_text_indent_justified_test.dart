// A justified paragraph with a publisher's `text-indent` keeps its first line inside
// the text column, and the indent keeps its width (the A8 showed first lines past
// the right margin and a third of the indent).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

const _text =
    'O meu fim evidente era atar as duas pontas da vida, e restaurar na velhice a '
    'adolescência. Pois, senhor, não consegui recompor o que foi nem o que fui.';

void main() {
  for (final align in ['justify', 'left']) {
    testWidgets('an indented $align paragraph keeps its first line in the column', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = MirrorAppSettings(await SharedPreferences.getInstance());
      const width = 300.0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: ReaderHtmlChapterContent(
                  html: '<p class="indented">$_text</p><p class="flush">$_text</p>',
                  css:
                      'p { margin: 0; padding: 0; text-align: $align; } '
                      '.indented { text-indent: 30pt; } .flush { text-indent: 0; }',
                  settings: settings,
                  bg: Colors.white,
                  fg: Colors.black,
                  bodyStyle: const TextStyle(fontSize: 10),
                  headingStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paragraphs = tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .where((p) => p.text.toPlainText().contains('O meu fim'))
          .toList();
      final indented = paragraphs.first;
      final flush = paragraphs.last;
      final plain = indented.text.toPlainText();
      final start = plain.indexOf('O meu');
      final firstGlyph = indented
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + 1),
          )
          .first;
      final flushStart = flush.text.toPlainText().indexOf('O meu');
      final flushGlyph = flush
          .getBoxesForSelection(
            TextSelection(baseOffset: flushStart, extentOffset: flushStart + 1),
          )
          .first;
      // 30pt is 40 logical pixels.
      expect(firstGlyph.left - flushGlyph.left, closeTo(40, 1));

      // The last drawn glyph of the first line, without its trailing space.
      final lineEnd = indented
          .getPositionForOffset(Offset(width + 50, firstGlyph.top + 2))
          .offset;
      var end = lineEnd;
      while (end > start && plain[end - 1].trim().isEmpty) {
        end--;
      }
      final lastGlyph = indented
          .getBoxesForSelection(TextSelection(baseOffset: end - 1, extentOffset: end))
          .last;
      final right = indented.localToGlobal(Offset(lastGlyph.right, 0)).dx;
      expect(right, lessThanOrEqualTo(width + 0.5));
      expect(tester.takeException(), isNull);
    });
  }
}
