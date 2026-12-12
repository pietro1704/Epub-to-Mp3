// TABLET-FLUTTER-NO-BOOK-NO-AUDIO-20261201: a long run of CSS without braces
// (an embedded font) must be scanned once, not once per character.
import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('small capitals stay fast with an embedded font in the sheet', () {
    final css =
        '@font-face { font-family: x; src: url("data:font/ttf;base64,${'A' * 100000}"); }\n'
        'p, .caps { font-variant: small-caps }';
    final watch = Stopwatch()..start();

    final html = withSmallCaps('<p class="caps">Synthetic words</p>', css);

    expect(html, contains('YNTHETIC'));
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });
}
