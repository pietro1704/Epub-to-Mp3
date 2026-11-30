// A publisher's `text-indent` shows on its own paragraphs (same synthetic fixture
// as the Apple reader), and the narration highlight stays on the right word.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lines = [
  'Epigraph line.',
  'First body line.',
  'Second body line.',
  'Plain division line.',
  'Third body line.',
  'Last body line.',
];
const _html =
    '<blockquote><p class="quote">Epigraph line.</p></blockquote>'
    '<p class="indented">First body line.</p><p class="flush">Second body line.</p>'
    '<div>Plain division line.</div><p class="indented">Third body line.</p>'
    '<p class="flush">Last body line.</p>';
const _css =
    '.quote { text-indent: 0; } .indented { text-indent: 30pt; } .flush { text-indent: 0; }';

Future<void> _pump(WidgetTester tester, String html, String css) async {
  SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          height: 600,
          child: RichReaderSurface(
            chapter: FulltextChapter(
              index: 0,
              text: _lines.join('\n'),
              html: html,
              css: css,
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
  );
  await tester.pumpAndSettle();
}

RenderParagraph _paragraph(WidgetTester tester, String line) => tester
    .allRenderObjects
    .whereType<RenderParagraph>()
    .singleWhere((p) => p.text.toPlainText().trim() == line);

/// Where the first letter of [line] is drawn, from the left of the screen.
double _left(WidgetTester tester, String line) {
  final paragraph = _paragraph(tester, line);
  final at = paragraph.text.toPlainText().indexOf(line[0]);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: at, extentOffset: at + 1),
      )
      .first;
  return paragraph.localToGlobal(Offset(box.left, 0)).dx;
}

void main() {
  testWidgets('each paragraph gets its own publisher indent', (tester) async {
    await _pump(tester, _html, _css);
    final margin = _left(tester, 'Second body line.');
    final indents = [
      for (final line in _lines.skip(1)) _left(tester, line) - margin,
    ];
    final expected = [40.0, 0.0, 0.0, 40.0, 0.0];
    for (var i = 0; i < expected.length; i++) {
      expect(indents[i], closeTo(expected[i], 1), reason: _lines[i + 1]);
    }
  });

  testWidgets('a type selector does not reach another element with its class', (
    tester,
  ) async {
    await _pump(
      tester,
      '<p class="indented">First body line.</p>'
          '<div class="indented">Second body line.</div>',
      'p.indented { text-indent: 24px }',
    );
    expect(
      _left(tester, 'First body line.') - _left(tester, 'Second body line.'),
      closeTo(24, 1),
    );
  });

  testWidgets('the narration highlight stays on the word of an indented line', (
    tester,
  ) async {
    await _pump(tester, _html, _css);
    final source = _lines.join('\n');
    final content = tester.renderObject<RenderBox>(
      find.byKey(const ValueKey('rich-reader-viewport')),
    );
    final geometry = ReaderDocumentGeometry.measure(content, source);
    final paragraph = _paragraph(tester, 'Third body line.');
    final plain = paragraph.text.toPlainText();
    final local = plain.indexOf('body');
    final wordBox = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: local, extentOffset: local + 4),
        )
        .single
        .toRect()
        .shift(paragraph.localToGlobal(Offset.zero, ancestor: content));
    final start = source.indexOf('body', source.indexOf('Third'));

    expect(geometry.boxesFor(TextRange(start: start, end: start + 4)), [
      wordBox,
    ]);
    // And back: the drawn position of that word reads as the same source offset.
    final mapped = geometry.paragraphs.singleWhere(
      (p) => identical(p.render, paragraph),
    );
    expect(mapped.sourceOffsetForLocal(local), start);
    // The indent is there, so the check above is about an indented line.
    expect(
      _left(tester, 'Third body line.') - _left(tester, 'Last body line.'),
      closeTo(40, 1),
    );
  });
}
