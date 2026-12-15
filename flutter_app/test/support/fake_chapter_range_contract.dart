/// Test-side stand-in for `converter_chapter_range_json_v1` (converter-core `chapter_range.rs`), used where the
/// native library is not loaded. The product code has no parser of its own; Rust owns the rule.
Map<String, dynamic> fakeChapterRangeContract(Map<String, dynamic> request) {
  final entries = [
    for (final e in (request['chapters'] as List? ?? const []))
      Map<String, Object?>.from(e as Map),
  ];
  final options = [
    for (final (position, e) in entries.indexed)
      () {
        final number = '${e['index']}'.trim().isEmpty
            ? '${position + 1}'
            : '${e['index']}'.trim();
        final title = '${e['name'] ?? ''}'.trim();
        return {
          'position': position,
          'number': number,
          'title': title,
          'label': title.isEmpty ? number : '$number $title',
        };
      }(),
  ];
  Map<String, dynamic> reply({
    bool all = false,
    int? start,
    int? end,
    String text = '',
    String? error,
  }) => {
    'all': all,
    'start': start,
    'end': end,
    'text': text,
    'error': error,
    'options': options,
  };
  if (request['all'] == true) {
    return reply(all: true);
  }
  final from = request['from'] as int?;
  final to = request['to'] as int?;
  if (from != null || to != null) {
    final s = from ?? to ?? 0;
    final e = to ?? from ?? s;
    if (s < 0 || e < s) {
      return reply(error: 'Chapter range is out of bounds.');
    }
    String number(int p) =>
        p < options.length ? '${options[p]['number']}' : '${p + 1}';
    final a = number(s), b = number(e);
    return reply(start: s, end: e, text: s == e ? a : '$a-$b');
  }
  final trimmed = '${request['text'] ?? ''}'.trim();
  if (trimmed.isEmpty) return reply(all: true);
  final r = _parseBookRangeFallback(trimmed, entries);
  if (r.error != null) return reply(error: r.error);
  String number(int p) =>
      p < options.length ? '${options[p]['number']}' : '${p + 1}';
  final a = number(r.start!), b = number(r.end!);
  return reply(
    start: r.start,
    end: r.end,
    text: r.start == r.end ? a : '$a-$b',
  );
}

({int? start, int? end, String? error}) _parseBookRangeFallback(
  String trimmed,
  List<Map<String, Object?>> entries,
) {
  final (startToken, endToken, splitError) = _splitRangeTokens(trimmed);
  if (splitError != null) return (start: null, end: null, error: splitError);
  if (_isZeroBasedToken(startToken) ||
      (endToken != null && _isZeroBasedToken(endToken))) {
    return (
      start: null,
      end: null,
      error: 'Chapter numbers follow the book starting at 1; 0-based positions are not accepted.',
    );
  }
  if (entries.isEmpty) {
    final startNum = _parsePositiveBookInt(startToken);
    final endNum = endToken == null
        ? startNum
        : _parsePositiveBookInt(endToken);
    if (startNum == null || endNum == null) {
      return (
        start: null,
        end: null,
        error: 'Chapter numbers must be positive integers starting at 1 up to 2147483647.',
      );
    }
    if (endNum < startNum) {
      return (
        start: null,
        end: null,
        error: 'To must be greater than or equal to From.',
      );
    }
    return (start: startNum - 1, end: endNum - 1, error: null);
  }

  final numbers = [for (final e in entries) '${e['index']}'];
  final hasNumeric = numbers.any((n) => RegExp(r'^[0-9]').hasMatch(n));
  final first = _resolveBookBound(numbers, startToken, 0, true, hasNumeric);
  if (first == null) {
    return (
      start: null,
      end: null,
      error: "Chapter '$startToken' matches no chapter in this book.",
    );
  }
  final endSelector = endToken ?? startToken;
  final last = _resolveBookBound(
    numbers,
    endSelector,
    first,
    false,
    hasNumeric,
  );
  if (last == null) {
    return (
      start: null,
      end: null,
      error:
          "Chapter '$endSelector' matches no chapter at or after '$startToken'.",
    );
  }
  return (start: first, end: last, error: null);
}

(String, String?, String?) _splitRangeTokens(String trimmed) {
  if (trimmed.contains('..')) {
    final parts = trimmed.split('..');
    if (parts.length != 2 ||
        parts[0].trim().isEmpty ||
        parts[1].trim().isEmpty) {
      return ('', null, "Chapter range '$trimmed' is invalid.");
    }
    return (parts[0].trim(), parts[1].trim(), null);
  }
  final parts = trimmed.split(RegExp(r'[-–—]'));
  if (parts.length > 2) {
    return ('', null, "Chapter range '$trimmed' is invalid.");
  }
  final first = parts[0].trim();
  if (parts.length == 1) return (first, null, null);
  final second = parts[1].trim();
  if (first.isEmpty && second.isNotEmpty) {
    return ('', null, 'Enter From when specifying To.');
  }
  if (first.isEmpty || second.isEmpty) {
    return ('', null, "Chapter range '$trimmed' is invalid.");
  }
  return (first, second, null);
}

bool _isZeroBasedToken(String token) {
  if (token.toLowerCase().startsWith('position:')) return true;
  return RegExp(r'^[0-9]+$').hasMatch(token) && int.tryParse(token) == 0;
}

int? _parsePositiveBookInt(String token) {
  if (!RegExp(r'^[0-9]+$').hasMatch(token)) return null;
  final value = int.tryParse(token);
  if (value == null || value < 1 || value > 2147483647) return null;
  return value;
}

int? _resolveBookBound(
  List<String> numbers,
  String selector,
  int from,
  bool isStart,
  bool hasNumeric,
) {
  final exact = numbers.indexOf(selector);
  if (exact >= 0) return exact >= from ? exact : null;
  final prefix = '$selector.';
  int? parent;
  for (var i = 0; i < numbers.length; i++) {
    if (numbers[i].startsWith(prefix)) {
      if (isStart) {
        parent = i;
        break;
      }
      parent = i;
    }
  }
  if (parent != null) return parent >= from ? parent : null;
  if (!hasNumeric) {
    final ordinal = _parsePositiveBookInt(selector);
    if (ordinal != null && ordinal <= numbers.length) {
      final position = ordinal - 1;
      return position >= from ? position : null;
    }
  }
  return null;
}
