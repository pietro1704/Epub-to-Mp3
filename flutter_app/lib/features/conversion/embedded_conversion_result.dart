import 'dart:convert';

import '../../models/tts_preferences.dart';
import 'embedded_conversion_contract.dart';

class ConvertedChapterAudio {
  const ConvertedChapterAudio({
    required this.chapterIndex,
    required this.path,
    required this.title,
    this.usedSelections = const [],
    this.fallbackUsed = false,
    this.ttsPolicyState,
    this.textOffset = 0,
  });

  final List<TtsSelection> usedSelections;
  final bool fallbackUsed;
  final Map<String, dynamic>? ttsPolicyState;
  final int chapterIndex;
  final int textOffset;
  final String path;
  final String title;

  static ConvertedChapterAudio fromNativeResult(
    String raw, {
    required int expectedChapterIndex,
  }) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> || decoded['audioPath'] is! String) {
      throw EmbeddedConversionFailure(
        'INVALID_CHAPTER_RESULT',
        'Rust converter returned no chapter audio path',
      );
    }
    final manifest = decoded['manifest'];
    final entries = manifest is Map ? manifest['chapters'] : null;
    if (entries is! List || entries.length != 1 || entries.single is! Map) {
      throw EmbeddedConversionFailure(
        'INVALID_CHAPTER_RESULT',
        'Rust converter did not return exactly one requested chapter',
      );
    }
    final entry = Map<String, dynamic>.from(entries.single as Map);
    final sourceIndex = entry['sourceIndex'];
    if (sourceIndex is! num || sourceIndex.toInt() != expectedChapterIndex) {
      throw EmbeddedConversionFailure(
        'CHAPTER_INDEX_MISMATCH',
        'Rust returned an unexpected source chapter for request $expectedChapterIndex',
      );
    }
    return ConvertedChapterAudio(
      chapterIndex: expectedChapterIndex,
      textOffset: (entry['textOffset'] as num?)?.toInt() ?? 0,
      path: decoded['audioPath'] as String,
      title: entry['title'] as String? ?? '',
      fallbackUsed: manifest['fallbackUsed'] == true,
      usedSelections: (manifest['usedSelections'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (selection) =>
                TtsSelection.fromJson(Map<String, dynamic>.from(selection)),
          )
          .toList(growable: false),
      ttsPolicyState: manifest['ttsPolicyState'] is Map
          ? Map<String, dynamic>.from(manifest['ttsPolicyState'] as Map)
          : null,
    );
  }
}

/// The one reading of converter-ffi's conversion result, shared by every transport: an inline
/// manifest answers its own JSON (it must hold chapters when [requireChapters]), a flat `{audioPath, manifestPath?}`
/// answers the manifest path or else the audio path, anything else is the raw text.
String decodeConversionResult(String raw, {bool requireChapters = false}) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic>) return raw;
  final manifest = decoded['manifest'];
  if (manifest is Map) {
    final chapters = manifest['chapters'];
    if (requireChapters && (chapters is! List || chapters.isEmpty)) {
      throw EmbeddedConversionFailure(
        'EMPTY_MANIFEST',
        'Rust converter returned no chapters',
      );
    }
    return jsonEncode(Map<String, dynamic>.from(manifest));
  }
  final audioPath = decoded['audioPath'];
  if (audioPath is String) {
    final manifestPath = decoded['manifestPath'];
    return manifestPath is String && manifestPath.isNotEmpty
        ? manifestPath
        : audioPath;
  }
  return raw;
}
