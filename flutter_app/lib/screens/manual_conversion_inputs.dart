import 'dart:io';

import '../models/tts_preferences.dart';

/// "5" is one chapter, "3-7" a range; anything else is reported as invalid.
({int? start, int? end, String? error}) parseChapterRange(String text) {
  final rangeMatch = RegExp(r'^([^-]*?)\s*(?:-\s*([^-]*?))?$')
      .firstMatch(text.trim());
  final startText = rangeMatch == null ? text.trim() : rangeMatch.group(1)!;
  final endText = rangeMatch?.group(2) ?? '';
  final start = int.tryParse(startText);
  final end = int.tryParse(endText);
  bool validPosition(String text, int? position) =>
      text.isEmpty ||
      (RegExp(r'^[0-9]+$').hasMatch(text) &&
          position != null &&
          position <= 2147483647);
  String? rangeError;
  if (!validPosition(startText, start) || !validPosition(endText, end)) {
    rangeError =
        'Chapter positions must be non-negative integers up to 2147483647.';
  } else if (start == null && end != null) {
    rangeError = 'Enter From when specifying To.';
  } else if (start != null && end != null && end < start) {
    rangeError = 'To must be greater than or equal to From.';
  }
  return (start: start, end: end, error: rangeError);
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
