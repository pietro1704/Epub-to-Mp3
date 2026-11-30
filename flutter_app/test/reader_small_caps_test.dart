import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:flutter_app/views/reader_chapter_content.dart';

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
}
