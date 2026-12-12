import 'dart:io';

import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a page without a text layer is narrated by its stored OCR text', () {
    final dir = Directory.systemTemp.createTempSync('ocrtexts');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pdf = '${dir.path}/scan.pdf';
    File('$pdf.ocr.json').writeAsStringSync('{"pages":{"2":"read by ocr","3":"ignored"}}');
    expect(
      withOcrPageTexts(pdf, ['typed', ' \n', 'layer', '']),
      ['typed', 'read by ocr', 'layer', ''],
    );
    expect(withOcrPageTexts('${dir.path}/none.pdf', ['']), ['']);
  });
}
