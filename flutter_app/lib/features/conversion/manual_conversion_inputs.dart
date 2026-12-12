import 'dart:io';

import '../../models/tts_preferences.dart';
import 'converter_core_json.dart';

/// Builds the `{index, name}` payloads Rust's `converter_chapter_range_json_v1`
/// expects from formatted `"<number> <title>"` picker labels.
List<Map<String, Object?>> chapterRangeEntriesFromLabels(
  List<String>? chapterLabels,
) {
  if (chapterLabels == null || chapterLabels.isEmpty) return const [];
  return [
    for (final (position, raw) in chapterLabels.indexed)
      () {
        final trimmed = raw.trim();
        final space = trimmed.indexOf(' ');
        final number = space < 0 ? trimmed : trimmed.substring(0, space);
        final name = space < 0 ? '' : trimmed.substring(space + 1).trim();
        return <String, Object?>{
          'index': number.isEmpty ? '${position + 1}' : number,
          'name': name,
        };
      }(),
  ];
}

/// Formats inclusive 0-based positions [from]..[to] into 1-based book-numbered
/// text (`"1"`, `"2.1"`, `"1-2.2"`), using Rust `converter_chapter_range_json_v1`
/// when available.
String formatBookChapterRange(int from, int to, {List<String>? chapterLabels}) {
  final entries = chapterRangeEntriesFromLabels(chapterLabels);
  if (entries.isNotEmpty) {
    final reply = ConverterCoreJson.sharedIfAvailable?.chapterRange({
      'chapters': entries,
      'from': from,
      'to': to,
    });
    if (reply != null && reply['error'] == null && reply['text'] is String) {
      return reply['text'] as String;
    }
    if (from >= 0 && to >= from && to < entries.length) {
      final startNumber = entries[from]['index'] as String;
      final endNumber = entries[to]['index'] as String;
      return from == to ? startNumber : '$startNumber-$endNumber';
    }
  }
  return from == to ? '${from + 1}' : '${from + 1}-${to + 1}';
}

/// Parses a user-typed 1-based book chapter range (`""`, `"1"`, `"2.1"`, `"1-2.2"`,
/// `"2.1..3"`) into inclusive 0-based engine positions (`start`, `end`).
/// Delegates to Rust's `converter_chapter_range_json_v1` when available.
({int? start, int? end, String? error}) parseChapterRange(
  String text, {
  List<String>? chapterLabels,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return (start: null, end: null, error: null);
  final entries = chapterRangeEntriesFromLabels(chapterLabels);
  final rust = ConverterCoreJson.sharedIfAvailable?.chapterRange({
    'chapters': entries,
    'text': trimmed,
  });
  if (rust != null) {
    if (rust['all'] == true) return (start: null, end: null, error: null);
    final error = rust['error'] as String?;
    if (error != null && error.isNotEmpty) {
      return (start: null, end: null, error: error);
    }
    return (
      start: rust['start'] as int?,
      end: rust['end'] as int?,
      error: null,
    );
  }
  return _parseBookRangeFallback(trimmed, entries);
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

/// The TTS preferences of a manual conversion: the saved ones, or the engine picked in the
/// form with the saved secondary when the form allows it.
TtsPreferences manualConversionPreferences({
  required String engine,
  required String voice,
  required bool allowSecondary,
  required TtsPreferences saved,
  SilenceTrim? silenceTrim,
}) {
  final manualPrimary = switch (engine) {
    'piper' => TtsSelection.automaticPiper,
    'system' => TtsSelection.system,
    _ => TtsSelection(
      engine: 'edge',
      voice: voice.isEmpty ? 'pt-BR-AntonioNeural' : voice,
    ),
  };
  return (engine == 'preferences'
          ? saved
          : TtsPreferences(
              primary: manualPrimary,
              secondary:
                  allowSecondary &&
                      saved.secondary?.representsSameRequest(manualPrimary) !=
                          true
                  ? saved.secondary
                  : null,
              allowOnlineFallback: allowSecondary && saved.allowOnlineFallback,
              policyVersion: saved.policyVersion,
              footnoteNarration: saved.footnoteNarration,
              silenceTrim: saved.silenceTrim,
              punctuationNarration: saved.punctuationNarration,
            ))
      .withSilenceTrim(silenceTrim ?? saved.silenceTrim);
}

/// The `conversion.log` the Rust core writes in [root] or in one job directory nested under
/// it (Android); null while there is none yet.
String? readRunningConversionLog(String root) {
  var file = File('$root/conversion.log');
  if (!file.existsSync()) {
    final nested = Directory(root)
        .listSync()
        .whereType<Directory>()
        .map((d) => File('${d.path}/conversion.log'));
    file = nested.firstWhere((f) => f.existsSync(), orElse: () => file);
  }
  if (!file.existsSync()) return null;
  return file.readAsStringSync();
}
