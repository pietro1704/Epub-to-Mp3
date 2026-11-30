// A publisher's `text-indent` shows on its own paragraphs (same synthetic fixture
// as the Apple reader), and the narration highlight stays on the right word.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
  final region = tester.state<SelectableRegionState>(
    find.byType(SelectableRegion),
  );
  region.selectAll(SelectionChangedCause.toolbar);
  await tester.pumpAndSettle();
  region.contextMenuButtonItems
      .singleWhere((item) => item.type == ContextMenuButtonType.copy)
      .onPressed!();
  await tester.pumpAndSettle();
  return copied;
}

void main() {
  testWidgets('TEMPORARY probe', (tester) async {
    await _pump(tester, _html, _css);
    for (final line in _lines.take(2)) {
      final p = _paragraph(tester, line);
      final text = p.text.toPlainText();
      final boxes = [
        for (var i = 0; i < 3; i++)
          p.getBoxesForSelection(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          ),
      ];
      debugPrint('PROBE runes ${text.runes.take(4).toList()}');
      debugPrint('PROBE origin ${p.localToGlobal(Offset.zero)} ${p.size}');
      debugPrint('PROBE boxes $boxes');
      debugPrint('PROBE span ${p.text.toStringDeep()}');
    }
    final region = tester.state<SelectableRegionState>(
      find.byType(SelectableRegion),
    );
    region.selectAll(SelectionChangedCause.toolbar);
    await tester.pumpAndSettle();
    debugPrint('PROBE items ${region.contextMenuButtonItems.map((i) => i.type)}');
    fail('probe output only');
  });
}
