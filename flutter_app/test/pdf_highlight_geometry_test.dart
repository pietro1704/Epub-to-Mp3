import 'package:flutter_app/services/reader/pdf_highlight_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

PdfRect _char(double x, double lineTop) =>
    PdfRect(x, lineTop, x + 5, lineTop - 10);

void main() {
  test('characters of one line become one rectangle per line', () {
    final chars = [
      for (var i = 0; i < 4; i++) _char(10.0 + i * 5, 700),
      for (var i = 0; i < 3; i++) _char(10.0 + i * 5, 680),
    ];
    final rects = pdfHighlightRects(chars, 1, 6);
    expect(rects.length, 2);
    expect((rects[0].left, rects[0].right), (15.0, 30.0));
    expect((rects[1].left, rects[1].right), (10.0, 20.0));
    expect(rects[0].top, 700);
    expect(rects[1].bottom, 670);
  });

  test('a range outside the characters, or an empty one, has no rectangle', () {
    final chars = [_char(10, 700), _char(15, 700)];
    expect(pdfHighlightRects(chars, 5, 9), isEmpty);
    expect(pdfHighlightRects(chars, 1, 1), isEmpty);
  });
}
