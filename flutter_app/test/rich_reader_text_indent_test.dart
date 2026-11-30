// A publisher's `text-indent` shows on its own paragraphs (same synthetic fixture
// as the Apple reader), and the narration highlight stays on the right word.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_app/views/reader_chapter_content.dart';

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
            // The text is selectable only when it can be played from.
            onPlayFromHere: (_) {},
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
    // Several elements may report the same render object.
    .toSet()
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

ReaderDocumentGeometry _measure(WidgetTester tester) =>
    ReaderDocumentGeometry.measure(
      tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('rich-reader-viewport')),
      ),
      _lines.join('\n'),
    );

/// What the reading position and a selection start read at each line's start.
List<(int?, int?)> _positions(WidgetTester tester) {
  final geometry = _measure(tester);
  return [
    for (final line in _lines)
      () {
        final paragraph = _paragraph(tester, line);
        final mapped = geometry.paragraphs.singleWhere(
          (p) => identical(p.render, paragraph),
        );
        final segment = geometry.segments.singleWhere(
          (s) => identical(s.render, paragraph),
        );
        return (
          geometry.sourceOffsetAt(mapped.origin.dy + 1),
          geometry.sourceOffsetForContentOffset(segment.start),
        );
      }(),
  ];
}

Future<String?> _copyAll(WidgetTester tester) async {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    },
  );
  // A mouse drag over the whole chapter, then the copy shortcut. It starts and
  // ends on text, and moves in steps like a real drag.
  final first = _paragraph(tester, _lines.first);
  final last = _paragraph(tester, _lines.last);
  final from = first.localToGlobal(const Offset(1, 10));
  final to = last.localToGlobal(last.size.bottomRight(const Offset(-1, -1)));
  final drag = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 50));
  for (var step = 1; step <= 8; step++) {
    await drag.moveTo(Offset.lerp(from, to, step / 8)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await drag.up();
  await tester.pumpAndSettle();
  final selection = tester
      .widget<SelectionListener>(find.byType(SelectionListener))
      .selectionNotifier
      .selection;
  expect(
    selection.status,
    SelectionStatus.uncollapsed,
    reason: 'drag from $from to $to selected ${selection.range}',
  );
  Actions.invoke(
    tester.element(find.byType(ReaderHtmlChapterContent)),
    CopySelectionTextIntent.copy,
  );
  await tester.pumpAndSettle();
  return copied;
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

  testWidgets('the saved reading position is the same with and without indent', (
    tester,
  ) async {
    await _pump(tester, _html, '');
    final plain = _positions(tester);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _html, _css);

    final source = _lines.join('\n');
    final starts = [for (final line in _lines) source.indexOf(line)];
    expect(_positions(tester), plain);
    expect([for (final p in plain) p.$1], starts);
    // Search and narration compare this text: the indent run is not part of it.
    for (final paragraph in _measure(tester).paragraphs) {
      expect(paragraph.rendered.text, isNot(contains('\u205F')));
      expect(paragraph.source.text, isNot(contains('\u205F')));
    }
  });

  testWidgets('copied text does not carry the indent', (tester) async {
    await _pump(tester, _html, '');
    final plain = await _copyAll(tester);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _html, _css);

    expect(plain, contains('First body line.'));
    expect(plain, contains(_lines.last));
    expect(await _copyAll(tester), plain);
  });
}
