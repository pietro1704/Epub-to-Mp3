/// Scalar <-> UTF-16 offsets of one chapter text, built once: a position tick bisects the
/// few astral characters instead of walking the whole chapter.
class ScalarUtf16Index {
  ScalarUtf16Index._(this._text, this._pairStarts);

  static ScalarUtf16Index? _last;

  factory ScalarUtf16Index.of(String text) {
    final cached = _last;
    if (cached != null && identical(cached._text, text)) return cached;
    final starts = <int>[];
    for (var i = 0; i < text.length - 1; i++) {
      final unit = text.codeUnitAt(i);
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        final next = text.codeUnitAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          starts.add(i);
          i++;
        }
      }
    }
    return _last = ScalarUtf16Index._(text, starts);
  }

  final String _text;

  /// UTF-16 index of each surrogate pair, ascending.
  final List<int> _pairStarts;

  int get scalarCount => _text.length - _pairStarts.length;

  int utf16(int scalar) {
    // Pair k begins at scalar _pairStarts[k] - k.
    var low = 0, high = _pairStarts.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_pairStarts[middle] - middle < scalar) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return scalar + low;
  }

  int scalar(int utf16) {
    var low = 0, high = _pairStarts.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_pairStarts[middle] < utf16) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return utf16 - low;
  }
}

/// UTF-16 offset in [chapter] of unit [index] of a sentence [text] starting at scalar [startChar].
/// converter-core trims the sentence but not its offset, and writes a wrapped `\r\n` as one unit.
int sentenceSourceOffset(String chapter, int startChar, String text, int index) {
  var source = ScalarUtf16Index.of(chapter).utf16(startChar).clamp(0, chapter.length);
  if (text.isNotEmpty && text[0].trim().isNotEmpty) {
    while (source < chapter.length &&
        chapter[source] != text[0] &&
        chapter[source].trim().isEmpty) {
      source++;
    }
  }
  for (var i = 0; i < index && source < chapter.length; i++, source++) {
    if (text[i] != '\r' && chapter.startsWith('\r\n', source)) source++;
  }
  return source;
}
