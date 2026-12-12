import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

// Parity with the Apple reader: rare selectors and `!important` in paragraph layout.
const _html =
    '<div data-role="front matter" lang="en-US">'
    '<p epub:type="bridgehead z" class="a">First.</p><p>Second.</p></div>';
const _base = 'p { text-indent: 24px }\n';

List<String> _indents(String css, [String html = _html]) => html_parser
    .parseFragment(withTextIndent(html, css, 16))
    .querySelectorAll('p')
    .map((p) => p.querySelector('reader-indent')?.attributes['width'] ?? '0')
    .toList();

/// The left and right edges of each paragraph shown.
Future<List<(double, double)>> _edges(
  WidgetTester tester,
  String html,
  String css,
) async {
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
  return [
    for (final text in ['First.', 'Second.'])
      if (find.textContaining(text, findRichText: true).evaluate().isNotEmpty)
        () {
          final finder = find.textContaining(text, findRichText: true).last;
          final left = tester.getTopLeft(finder).dx;
          final box = tester.renderObject<RenderBox>(finder);
          return (left, left + box.size.width);
        }(),
  ];
}

void main() {
  const both = ['0', '0'];
  const first = ['0', '24.0'];
  const second = ['24.0', '0'];
  const neither = ['24.0', '24.0'];

  for (final (selector, expected) in [
    ('p:last-child', second),
    ('div:last-child p', both),
    ('p:not(.a)', second),
    ('p:not(:first-child)', second),
    ('p:not([epub|type])', second),
    ('p[epub|type]', first),
    ('p[epub|type~="z"]', first),
    ('[data-role="front matter"] p', both),
    ('div[lang|=en] > p:first-child', first),
    ('[data-role^=front] > p', both),
    ("div[data-role\$='matter'] p", both),
    ('div[data-role*="nt ma"] p', both),
    ('p[data-x]', neither),
    ('p[epub|type=z]', neither),
    ('p:not(p)', neither),
    ('p:not(div p)', neither),
    ('p:not(:hover)', neither),
    ('div:first-child p:not(p.a):last-child', second),
  ]) {
    test('selector $selector', () {
      expect(_indents('$_base$selector { text-indent: 0 }'), expected);
    });
  }

  test('an important indent outranks specificity', () {
    for (final (css, expected) in [
      ('p { text-indent: 0 !important }\ndiv p.a { text-indent: 9px }', both),
      (
        'div p { text-indent: 9px ! important; }\n.a { text-indent: 0 }',
        ['9.0', '9.0'],
      ),
      (
        'p { text-indent: 3px !important }\n.a { text-indent: 0 !important }',
        ['0', '3.0'],
      ),
    ]) {
      expect(_indents('$_base$css'), expected, reason: css);
    }
    expect(
      _indents(
        'p { text-indent: 9px !important }',
        '<p style="text-indent: 30px">First.</p>',
      ),
      ['9.0'],
    );
  });

  testWidgets('an important margin outranks specificity', (tester) async {
    final plain = await _edges(tester, _html, '');
    final shown = await _edges(
      tester,
      _html,
      'div > p { margin: 0 12px !important }\n.a { margin-left: 30px }',
    );
    for (var i = 0; i < 2; i++) {
      expect(shown[i].$1 - plain[i].$1, closeTo(12, 0.5), reason: 'left $i');
      expect(plain[i].$2 - shown[i].$2, closeTo(12, 0.5), reason: 'right $i');
    }
  });

  testWidgets('an inline style loses only to an important rule', (
    tester,
  ) async {
    const html = '<p style="margin-left: 6px">First.</p>';
    final plain = await _edges(tester, '<p>First.</p>', '');
    for (final (css, left) in [
      ('p { margin-left: 12px }', 6),
      ('p { margin-left: 12px !important }', 12),
    ]) {
      final shown = await _edges(tester, html, css);
      expect(shown[0].$1 - plain[0].$1, closeTo(left, 0.5), reason: css);
    }
  });
}
