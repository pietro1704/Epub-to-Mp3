import 'dart:async';
import 'dart:math';

import 'package:pdfrx/pdfrx.dart';

import '../conversion/pdf_ocr_sidecar.dart';
import 'pdf_highlight_geometry.dart';

// Page text, OCR text and search over a PDF, without a viewer.

const _accentFrom = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
const _accentTo = 'aaaaaaceeeeiiiinooooouuuuyy';

/// Lowercases and strips Latin accents one char for one char, so offsets stay valid.
String foldForSearch(String text) {
  final out = StringBuffer();
  for (final c in text.toLowerCase().split('')) {
    final i = _accentFrom.indexOf(c);
    out.write(i < 0 ? c : _accentTo[i]);
  }
  return out.toString();
}

/// Start offsets of every case- and accent-insensitive match of [query] in [text].
List<int> pdfSearchOffsets(String text, String query) {
  final hay = foldForSearch(text);
  final needle = foldForSearch(query);
  if (needle.isEmpty) return const [];
  return [
    for (
      var at = hay.indexOf(needle);
      at >= 0;
      at = hay.indexOf(needle, at + needle.length)
    )
      at,
  ];
}

/// OCR character rectangles of one-based [page] from the sidecar next to [pdfPath], or empty.
List<PdfRect> pdfOcrCharacterRects(
  String pdfPath,
  int page,
  double pageWidth,
  double pageHeight,
) {
  try {
    final map = PdfOcrSidecar.read(pdfPath);
    final text = (map['pages'] as Map)['$page'] as String?;
    final raw = (map['words'] as Map?)?['$page'] as List?;
    if (text == null || raw == null) return const [];
    final words = [
      for (final w in raw.cast<Map>())
        OcrWordBox(
          (w['start'] as num).toInt(),
          (w['length'] as num).toInt(),
          (w['x'] as num).toDouble(),
          (w['y'] as num).toDouble(),
          (w['width'] as num).toDouble(),
          (w['height'] as num).toDouble(),
        ),
    ];
    return ocrCharacterRects(words, text.length, pageWidth, pageHeight);
  } on Object {
    return const [];
  }
}

/// Matches (zero based page, character range) of [query] in the OCR text kept in the sidecar next
/// to the PDF. A scanned page has no text layer, so its words are only there; the range lets the
/// word boxes of the sidecar highlight the match.
List<PdfHighlight> pdfOcrSearchHits(String pdfPath, String query) {
  final needle = foldForSearch(query);
  if (needle.isEmpty) return const [];
  try {
    final map = PdfOcrSidecar.read(pdfPath);
    final hits = <PdfHighlight>[];
    for (final entry in (map['pages'] as Map).entries) {
      final page = int.parse('${entry.key}') - 1;
      final text = foldForSearch('${entry.value}');
      var at = text.indexOf(needle);
      while (at >= 0) {
        hits.add(PdfHighlight(page, at, at + needle.length));
        at = text.indexOf(needle, at + needle.length);
      }
    }
    return hits;
  } on Object {
    return const [];
  }
}

/// Index of the character at or just beside ([x], [y]) in PDF page coordinates, or null.
int? pdfCharacterAt(List<PdfRect> characters, double x, double y) {
  // pdfium boxes hug the glyphs, so a finger gets some slack, in PDF points.
  const reach = 6.0;
  int? nearest;
  var distance = reach * reach;
  for (var i = 0; i < characters.length; i++) {
    final c = characters[i];
    if (c.isEmpty) continue;
    final dx = max(0.0, max(c.left - x, x - c.right));
    final dy = max(0.0, max(c.bottom - y, y - c.top));
    final away = dx * dx + dy * dy;
    if (away == 0) return i;
    if (away <= distance) {
      nearest = i;
      distance = away;
    }
  }
  return nearest;
}

/// Where the word around the UTF-16 offset [character] of [text] starts.
int pdfWordStart(String text, int character) {
  final space = RegExp(r'\s');
  var start = character.clamp(0, text.length);
  while (start > 0 && !space.hasMatch(text[start - 1])) {
    start--;
  }
  return start;
}

/// Text layer of [page], waiting for it: the viewer loads pages progressively and
/// loadText() is null until then. Null when the document closes first.
Future<PdfPageRawText?> pdfPageRawText(PdfPage page) async =>
    (await page.waitForLoaded())?.loadText();

/// OCR text of one-based [page] from the sidecar next to [pdfPath], or empty.
String pdfOcrPageText(String pdfPath, int page) {
  try {
    final map = PdfOcrSidecar.read(pdfPath);
    return (map['pages'] as Map)['$page'] as String? ?? '';
  } on Object {
    return '';
  }
}

/// What each page says for the narration map.
/// Like Apple, a page without a text layer says its stored OCR text.
List<String> withOcrPageTexts(String pdfPath, List<String> textLayers) => [
  for (final (index, text) in textLayers.indexed)
    text.trim().isEmpty ? pdfOcrPageText(pdfPath, index + 1) : text,
];

/// A highlight on the zero-based [page] at page text characters [start]..[end).
class PdfHighlight {
  const PdfHighlight(this.page, this.start, this.end, {this.measured = false});
  final int page;
  final int start;
  final int end;
  final bool measured;

  @override
  bool operator ==(Object other) =>
      other is PdfHighlight &&
      other.page == page &&
      other.start == start &&
      other.end == end &&
      other.measured == measured;

  @override
  int get hashCode => Object.hash(page, start, end, measured);
}
