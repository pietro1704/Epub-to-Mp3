import 'dart:io';

import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a scanned page gets highlight rectangles from the sidecar word boxes', () {
    final dir = Directory.systemTemp.createTempSync('ocrhl');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pdf = '${dir.path}/scan.pdf';
    File('$pdf.ocr.json').writeAsStringSync(
      '{"pages":{"2":"ab cd"},"words":{"2":['
      '{"start":0,"length":2,"x":0.1,"y":0.5,"width":0.2,"height":0.1},'
      '{"start":3,"length":2,"x":0.4,"y":0.5,"width":0.2,"height":0.1}]}}',
    );
    final rects = pdfOcrCharacterRects(pdf, 2, 1000, 2000);
    expect(rects.length, 5);
    expect(rects[0].left, closeTo(100, 1e-6));
    expect(rects[4].right, closeTo(600, 1e-6));
    expect(pdfOcrCharacterRects(pdf, 3, 1000, 2000), isEmpty);
  });
}
