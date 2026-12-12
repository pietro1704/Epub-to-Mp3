import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

void main() {
  String shown(String html, String? css) =>
      html_parser.parseFragment(withSmallCaps(html, css)).text!;

  test('inline small caps work in the short and long forms', () {
    const html =
        '<p>Plain <span style="font-variant: small-caps">short form</span> and '
        "<span style='font-variant-caps: small-caps'>long form</span>.</p>"
        '<p>The text font-variant: small-caps stays.</p>';

    expect(
      shown(html, null),
      'Plain SHORT FORM and LONG FORM.The text font-variant: small-caps stays.',
    );
  });

  test('a sheet rule may use the long form', () {
    expect(
      shown(
        '<p class="sc">long form</p><p>plain</p>',
        '.sc { font-variant-caps: small-caps; }',
      ),
      'LONG FORMplain',
    );
  });

  test('the font shorthand may ask for small caps', () {
    expect(
      shown(
        '<p class="sc">sheet words</p><p>plain</p>'
            '<p style="font: italic small-caps 1em serif">inline words</p>'
            '<p style="font: 1em serif">kept</p>',
        '.sc { font: small-caps 1em serif; }',
      ),
      'SHEET WORDSplainINLINE WORDSkept',
    );
  });
}
