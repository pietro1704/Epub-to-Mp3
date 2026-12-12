import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

// Parity with Apple #2015: descendant and child selectors in paragraph layout.
void main() {
  List<String> indents(String css) => html_parser
      .parseFragment(
        withTextIndent(
          '<div class="poem"><p>First.</p></div><p>Second.</p>',
          css,
          16,
        ),
      )
      .querySelectorAll('p')
      .map((p) => p.querySelector('reader-indent')?.attributes['width'] ?? '0')
      .toList();

  test('descendant and child selectors reach their paragraph only', () {
    for (final css in ['div p', '.poem p', 'div.poem > p']) {
      expect(indents('$css { text-indent: 24px }'), ['24.0', '0'], reason: css);
    }
    expect(indents('section p { text-indent: 24px }'), ['0', '0']);
  });

  test('selectors may start at body or html', () {
    expect(indents('body > div > p { text-indent: 24px }'), ['24.0', '0']);
    expect(indents('html > body p { text-indent: 24px }'), ['24.0', '24.0']);
    expect(
      indents('p { text-indent: 24px }\nbody div p { text-indent: 8px }'),
      ['8.0', '24.0'],
    );
  });

  test('an indent on body is inherited', () {
    expect(indents('body { text-indent: 24px }'), ['24.0', '24.0']);
  });
}
