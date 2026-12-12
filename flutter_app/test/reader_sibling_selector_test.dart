import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

// Parity with Apple #2019: sibling and first-child selectors in paragraph layout.
void main() {
  const flat = '<h2>Title</h2>\n<p>First.</p>\n<p>Second.</p>';
  const boxed = '<h2>Title</h2><div><p>First.</p><p>Second.</p></div>';
  List<String> apply(String css, String html) => html_parser
      .parseFragment(withTextIndent(html, css, 16))
      .querySelectorAll('p')
      .map((p) => p.querySelector('reader-indent')?.attributes['width'] ?? '0')
      .toList();
  List<String> indents(String rule, [String html = flat]) =>
      apply('p { text-indent: 24px }\n$rule { text-indent: 0 }', html);

  const none = ['0', '0'];
  const both = ['24.0', '24.0'];
  const second = ['0', '24.0'];
  const first = ['24.0', '0'];

  test('sibling selectors reach the paragraph layout', () {
    expect(indents('h2 + p'), second);
    expect(indents('h2+p'), second);
    expect(indents('h2 ~ p'), none);
    expect(indents('p + p'), first);
    expect(indents('h2 + div p', boxed), none);
    expect(
      indents('h2 + p', '<h2>Title</h2><hr/><p>First.</p><p>Second.</p>'),
      both,
    );
  });

  test('first-child and first-of-type reach the paragraph layout', () {
    expect(indents('p:first-of-type'), second);
    expect(indents('p:first-child', boxed), second);
    expect(indents('p:first-child'), both);
  });

  test('a pseudo-class weighs as much as a class', () {
    for (final pseudo in ['p:first-of-type', 'p:first-child']) {
      expect(
        apply('$pseudo { text-indent: 0 }\np { text-indent: 24px }', boxed),
        second,
        reason: pseudo,
      );
    }
  });

  test('a child combinator tries every matching ancestor', () {
    expect(
      indents(
        'section > div p',
        '<h2>Title</h2><section><div><div><p>First.</p></div></div></section>'
            '<p>Second.</p>',
      ),
      second,
    );
  });
}
