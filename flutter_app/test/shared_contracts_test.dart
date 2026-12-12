// The shared contract cases of converter-core: Flutter's own mirrors of a rule
// always, and what converter-ffi binds when a built library is given.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/chapter_duration_estimate.dart';
import 'package:flutter_app/features/playback/playback_clock.dart';
import 'package:flutter_app/features/reader/narration_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs every case [operations] covers and returns how many there were.
int _runCases(Map<String, Object? Function(Map<String, dynamic>)> operations) {
  var cases = 0;
  final files = Directory(
    '../crates/converter-core/tests/contracts',
  ).listSync().whereType<File>();
  for (final file in files.where((file) => file.path.endsWith('.json'))) {
    final contract = jsonDecode(file.readAsStringSync()) as Map;
    final run = operations[contract['operation']];
    if (run == null) continue;
    expect(
      run((contract['input'] as Map).cast<String, dynamic>()),
      contract['expected'],
      reason: file.path,
    );
    cases++;
  }
  return cases;
}

Map<String, Object?> _playbackClock(Map<String, dynamic> input) => {
  'seconds': [
    for (final time in input['times'] as List)
      clockSeconds(
        ((time as Map)['audioSeconds'] as num).toDouble(),
        (time['speed'] as num).toDouble(),
      ),
  ],
};

Map<String, Object?> _chapterWordCount(Map<String, dynamic> input) => {
  'words': [
    for (final entry in (input['texts'] as List).cast<Map>())
      chapterWordCount(
        entry['text'] as String,
        textOffset: entry['textOffset'] as int? ?? 0,
      ),
  ],
};

Map<String, Object?> _followPairing(Map<String, dynamic> input) {
  final pairing = NarrationPairing();
  final turns = <int?>[];
  for (final step in (input['steps'] as List).cast<Map>()) {
    switch (step['type']) {
      case 'manualTurn':
        pairing.suspendAfterManualTurn();
      case 'resume':
        pairing.resume();
      case 'narrated':
        turns.add(
          pairing.targetPage(
            shown: step['shown'] as int,
            narrated: step['narrated'] as int?,
            follow: step['follow'] as bool,
          ),
        );
      default:
        fail('unknown follow step ${step['type']}');
    }
  }
  return {'turns': turns};
}

void main() {
  final library = Platform.environment['TTS_TEST_FFI_LIBRARY'];

  test("Flutter's rules match their contract cases", () {
    final cases = _runCases({
      'playbackClock': _playbackClock,
      'chapterWordCount': _chapterWordCount,
    });
    expect(cases, 2);
  });

  test(
    'converter-ffi matches every contract case it binds',
    () {
      final core = ConverterCoreJson(DynamicLibrary.open(library!));
      ConverterCoreJson.shared = core;
      addTearDown(() => ConverterCoreJson.shared = null);
      expect(
        _runCases({
          'pdfReadingMap': core.pdfReadingMap,
          'chapterDownloads': core.chapterDownloads,
          'conversionQueue': core.conversionQueue,
          'conversionChapterProgress': core.conversionChapterProgress,
          'libraryRecentOrder': core.libraryRecentOrder,
          'playbackResumeRewind': (input) => {
            'rewinds': [
              for (final resume in input['resumes'] as List)
                core.playbackResumeRewind(
                  (resume as Map).cast<String, dynamic>(),
                ),
            ],
          },
          'chapterDurationEstimate': core.chapterDurationEstimates,
          // NarrationPairing and SyncEngine reach the library through ConverterCoreJson.shared.
          'followPairing': _followPairing,
          'sentenceTiming': (input) => {
            'results': [
              for (final chapter in (input['chapters'] as List).cast<Map>())
                core.sentenceTiming(chapter.cast<String, dynamic>()),
            ],
          },
        }),
        greaterThan(0),
      );
    },
    skip: library == null
        ? 'Provide an explicitly built converter-ffi library'
        : false,
  );
}
