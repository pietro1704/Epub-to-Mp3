import 'dart:io';

import 'package:flutter_app/services/reader/pdf_highlight_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

// Sidecar word boxes built from the exact pdfrx character rectangles of a text page must
// give back the same rectangles. Runs only with PDFIUM_PATH and PDF_GEOMETRY_FILE set.
void main() {
  final file = Platform.environment['PDF_GEOMETRY_FILE'];
  final ready =
      file != null &&
      File(file).existsSync() &&
      Platform.environment['PDFIUM_PATH'] != null;
  test('OCR word boxes reproduce the pdfrx character rectangles', () async {
    pdfrxInitialize(tmpPath: Directory.systemTemp.path);
    final doc = await PdfDocument.openFile(file!);
    final page = doc.pages.first;
    final text = (await page.loadText())!;
    final rects = text.charRects;
    final full = text.fullText;
    final matches = RegExp(r'\S+').allMatches(full).toList();
    final words = <OcrWordBox>[];
    for (final m in matches) {
      final box = rects
          .sublist(m.start, m.end)
          .reduce(
            (a, b) => PdfRect(
              a.left < b.left ? a.left : b.left,
              a.top > b.top ? a.top : b.top,
              a.right > b.right ? a.right : b.right,
              a.bottom < b.bottom ? a.bottom : b.bottom,
            ),
          );
      words.add(
        OcrWordBox(
          m.start,
          m.end - m.start,
          box.left / page.width,
          box.bottom / page.height,
          (box.right - box.left) / page.width,
          (box.top - box.bottom) / page.height,
        ),
      );
    }
    final back = ocrCharacterRects(words, full.length, page.width, page.height);
    for (final m in matches.take(12)) {
      final a = rects[m.start];
      final b = back[m.start];
      // ignore: avoid_print
      print('WORD ${m.group(0)} pdfrx=$a back=$b');
      expect(b.left, closeTo(a.left, 3));
      expect(b.bottom, closeTo(a.bottom, 4));
      expect(b.top, closeTo(a.top, 4));
    }
    await doc.dispose();
  }, skip: ready ? false : 'set PDFIUM_PATH and PDF_GEOMETRY_FILE');
}
