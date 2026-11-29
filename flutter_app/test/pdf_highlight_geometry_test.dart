import 'package:flutter_app/services/reader/pdf_highlight_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

PdfRect _char(double x, double lineTop) =>
    PdfRect(x, lineTop, x + 5, lineTop - 10);

void main() {
  ocrTests();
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

void ocrTests() {
  test('OCR words give every character its word box, merged per line', () {
    final chars = ocrCharacterRects(
      const [
        OcrWordBox(0, 2, 0.1, 0.5, 0.2, 0.1),
        OcrWordBox(3, 2, 0.4, 0.5, 0.2, 0.1),
      ],
      5,
      1000,
      2000,
    );
    expect(chars.length, 5);
    expect(chars[2].isEmpty, isTrue);
    final rects = pdfHighlightRects(chars, 0, 5);
    expect(rects.length, 1);
    expect(rects[0].left, closeTo(100, 1e-6));
    expect(rects[0].right, closeTo(600, 1e-6));
    expect(rects[0].bottom, closeTo(1000, 1e-6));
    expect(rects[0].top, closeTo(1200, 1e-6));
  });
}
