import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

// Paragraph margin-right and padding-left, case for case with the Apple reader.
Future<void> _show(WidgetTester tester, String html, String css) async {
  SharedPreferences.setMockInitialValues({});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: ReaderHtmlChapterContent(
              html: html,
              css: css,
              settings: settings,
              bg: Colors.white,
              fg: Colors.black,
              bodyStyle: const TextStyle(fontSize: 18),
              headingStyle: const TextStyle(fontSize: 24),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _text =
    'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu';

/// The paragraph's left and right edges inside the 400 px page.
Future<(double, double)> _edges(
  WidgetTester tester,
  String css, {
  String wrapper = '',
  String paragraph = '',
}) async {
  await _show(tester, '<div $wrapper><p $paragraph>$_text</p></div>', css);
  final finder = find.textContaining('alpha', findRichText: true).last;
  final box = tester.renderObject<RenderBox>(finder);
  final left = tester.getTopLeft(finder).dx;
  return (left, left + box.size.width);
}

void main() {
  const own = 'class="m"';
  const outer = 'class="w"';

  testWidgets('margin-right narrows the paragraph', (tester) async {
    final plain = await _edges(tester, '');
    for (final (css, wrapper, paragraph) in [
      ('.m { margin-right: 60px }', '', own),
      ('', '', 'style="margin-right: 60px"'),
      ('.m { margin: 0 60px 0 0 }', '', own),
      ('.w { margin-right: 60px }', outer, ''),
      ('div > p { margin-right: 60px }', '', ''),
      ('.w { margin-right: 20px } .m { margin-right: 40px }', outer, own),
    ]) {
      expect(
        await _edges(tester, css, wrapper: wrapper, paragraph: paragraph),
        (plain.$1, plain.$2 - 60),
        reason: '$css $paragraph',
      );
    }
  });

  testWidgets('padding-left moves the left edge only', (tester) async {
    final plain = await _edges(tester, '');
    for (final (css, wrapper, paragraph) in [
      ('.m { padding-left: 60px }', '', own),
      ('', '', 'style="padding-left: 60px"'),
      ('.m { padding: 0 0 0 60px }', '', own),
      ('.w { padding-left: 60px }', outer, ''),
      ('div p { padding-left: 60px }', '', ''),
      ('.m { margin-left: 20px; padding-left: 40px }', '', own),
    ]) {
      expect(
        await _edges(tester, css, wrapper: wrapper, paragraph: paragraph),
        (plain.$1 + 60, plain.$2),
        reason: '$css $paragraph',
      );
    }
  });

  // The Apple fixtures. Each pair is the left and right inset in logical pixels (Apple points) added to
  // `First.` and `Second.`.
  testWidgets('the Apple paragraph box fixtures', (tester) async {
    const html = '<div class="poem"><p>First.</p></div><p>Second.</p>';
    Future<List<(double, double)>> boxes(String css) async {
      await _show(tester, html, css);
      return [
        for (final text in ['First.', 'Second.'])
          () {
            final finder = find.textContaining(text, findRichText: true).last;
            final left = tester.getTopLeft(finder).dx;
            final box = tester.renderObject<RenderBox>(finder);
            return (left, left + box.size.width);
          }(),
      ];
    }

    final plain = await boxes('');
    for (final (css, expected) in [
      ('p{margin-right:24pt}', [(0, 24), (0, 24)]),
      ('p{margin:0 24pt 0 0}', [(0, 24), (0, 24)]),
      ('p{margin:0 24pt}', [(24, 24), (24, 24)]),
      ('.poem{margin-right:12pt} p{margin-right:24pt}', [(0, 36), (0, 24)]),
      ('p{padding-left:24pt}', [(24, 0), (24, 0)]),
      ('.poem{padding-left:24pt} p{margin-left:8pt}', [(32, 0), (8, 0)]),
      ('.poem{padding:0 0 0 24pt}', [(24, 0), (0, 0)]),
    ]) {
      final shown = await boxes(css);
      final insets = [
        for (var i = 0; i < 2; i++) ...[
          (shown[i].$1 - plain[i].$1),
          (plain[i].$2 - shown[i].$2),
        ],
      ];
      final wanted = [
        for (final (left, right) in expected) ...[left, right],
      ];
      for (var i = 0; i < 4; i++) {
        expect(insets[i], closeTo(wanted[i], 0.5), reason: '$css $insets');
      }
    }
  });
}
