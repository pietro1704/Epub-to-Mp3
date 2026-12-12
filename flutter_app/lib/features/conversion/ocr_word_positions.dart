import 'dart:convert';

/// One word as recognised in a page image: pixel box, top-left origin.
typedef OcrElement = ({String text, num left, num top, num width, num height});

/// Page text plus the word-box JSON of the Rust sidecar.
typedef OcrReading = ({String text, String words});

/// Places recognised words in the page text, with boxes as fractions of the page measured
/// from the bottom-left (same format as the Android `OcrWordPositions`).
String ocrWordsJson(
  String text,
  Iterable<OcrElement> elements,
  num width,
  num height,
) {
  if (width <= 0 || height <= 0) return '[]';
  num fraction(num value) => num.parse(value.toStringAsFixed(4));
  final out = <Map<String, num>>[];
  var cursor = 0;
  for (final e in elements) {
    if (e.text.isEmpty) continue;
    final start = text.indexOf(e.text, cursor);
    if (start < 0) continue;
    cursor = start + e.text.length;
    out.add({
      'start': start,
      'length': e.text.length,
      'x': fraction(e.left / width),
      'y': fraction(1 - (e.top + e.height) / height),
      'width': fraction(e.width / width),
      'height': fraction(e.height / height),
    });
  }
  return jsonEncode(out);
}
