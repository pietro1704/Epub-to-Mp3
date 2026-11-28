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
