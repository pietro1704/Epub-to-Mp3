import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

// Parity with Apple #2022: id selectors in paragraph layout.
const _html =
    '<div data-id="other" id="Dedication"><p id="lead" class="a">First.</p>'
    '</div><p>Second.</p>';
const _base = 'p { text-indent: 24px }\n';

List<String> _indents(String css) => html_parser
    .parseFragment(withTextIndent(_html, _base + css, 16))
    .querySelectorAll('p')
    .map((p) => p.querySelector('reader-indent')?.attributes['width'] ?? '0')
    .toList();

Future<List<double>> _lefts(WidgetTester tester, String css) async {
  SharedPreferences.setMockInitialValues({});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: ReaderHtmlChapterContent(
              html: _html,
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
      tester.getTopLeft(find.textContaining(text, findRichText: true).last).dx,
  ];
}

void main() {
  test('id selectors reach their paragraph only', () {
    for (final css in [
      '#Dedication p { text-indent: 0 }',
      'div#Dedication > p { text-indent: 0 }',
      '#lead { text-indent: 0 }',
      'p#lead.a { text-indent: 0 }',
    ]) {
      expect(_indents(css), ['0', '24.0'], reason: css);
    }
    for (final css in [
      '#other p { text-indent: 0 }',
      'li#lead { text-indent: 0 }',
      '#lead.b { text-indent: 0 }',
    ]) {
      expect(_indents(css), ['24.0', '24.0'], reason: css);
    }
  });

  test('an id outranks classes and elements written after it', () {
    expect(_indents('#lead { text-indent: 0 }\ndiv p.a { text-indent: 9px }'), [
      '0',
      '24.0',
    ]);
  });

  testWidgets('a margin on an id moves its box only', (tester) async {
    final plain = await _lefts(tester, '');
    final shown = await _lefts(tester, '#Dedication { margin-left: 12px }');
    expect(shown[0] - plain[0], closeTo(12, 0.5));
    expect(shown[1] - plain[1], closeTo(0, 0.5));
  });
}
