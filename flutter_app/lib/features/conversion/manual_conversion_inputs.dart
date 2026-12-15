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
  return (
    start: null,
    end: null,
    error: 'Chapter ranges need the converter runtime.',
  );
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
