import 'dart:math' as math;

import 'package:pdfrx/pdfrx.dart';

/// The characters [start]..[end) of a page as one rectangle per line, in PDF page coordinates.
List<PdfRect> pdfHighlightRects(List<PdfRect> characters, int start, int end) {
  final from = math.max(0, start), to = math.min(end, characters.length);
  final lines = <PdfRect>[];
  for (var i = from; i < to; i++) {
    final c = characters[i];
    if (c.isEmpty) continue;
    if (lines.isNotEmpty) {
      final last = lines.last;
      final overlap = math.min(last.top, c.top) - math.max(last.bottom, c.bottom);
      if (overlap > (c.top - c.bottom) / 2) {
        lines[lines.length - 1] = PdfRect(
          math.min(last.left, c.left),
          math.max(last.top, c.top),
          math.max(last.right, c.right),
          math.min(last.bottom, c.bottom),
        );
        continue;
      }
    }
    lines.add(c);
  }
  return lines;
}

/// One word the platform OCR recognised: a UTF-16 range of the page text and its box as
/// fractions of the page, measured from the bottom-left (the sidecar format).
class OcrWordBox {
  const OcrWordBox(this.start, this.length, this.x, this.y, this.width, this.height);
  final int start, length;
  final double x, y, width, height;
}

/// Per-character rectangles for an OCR page, in PDF page points: every character of a word
/// takes the word's box, so [pdfHighlightRects] can merge a sentence into one box per line.
List<PdfRect> ocrCharacterRects(
  List<OcrWordBox> words,
  int textLength,
  double pageWidth,
  double pageHeight,
) {
  final chars = List<PdfRect>.filled(textLength, const PdfRect(0, 0, 0, 0));
  for (final w in words) {
    final box = PdfRect(
      w.x * pageWidth,
      (w.y + w.height) * pageHeight,
      (w.x + w.width) * pageWidth,
      w.y * pageHeight,
    );
    for (var i = w.start; i < w.start + w.length && i < textLength; i++) {
      if (i >= 0) chars[i] = box;
    }
  }
  return chars;
}
