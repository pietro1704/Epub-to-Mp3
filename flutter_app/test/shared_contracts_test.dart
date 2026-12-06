// The shared contract cases of converter-core: Flutter's own mirrors of a rule
// always, and what converter-ffi binds when a built library is given.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/screens/library_screen.dart' show sortBooksByRecentPlayback;
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/services/playback/playback_clock.dart';
import 'package:flutter_app/services/reader/narration_pairing.dart';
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

Map<String, Object?> _libraryRecentOrder(Map<String, dynamic> input) {
  DateTime? at(Object? millis) => millis == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch((millis as num).toInt());
  final books = [
    for (final entry in (input['books'] as List).cast<Map>())
      BookEntity(
        id: entry['id'] as String,
        title: '',
        filePath: '',
        displayFilename: '',
        addedAt: at(entry['addedAt'])!,
        lastOpenedAt: at(entry['lastOpenedAt']),
        lastPlayedAt: at(entry['lastPlayedAt']),
      ),
  ];
  return {'ids': sortBooksByRecentPlayback(books).map((book) => book.id).toList()};
}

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
      'followPairing': _followPairing,
      'libraryRecentOrder': _libraryRecentOrder,
    });
    expect(cases, 3);
  });

  test(
    'converter-ffi matches every contract case it binds',
    () {
      final core = ConverterCoreJson(DynamicLibrary.open(library!));
      expect(
        _runCases({
          'pdfReadingMap': core.pdfReadingMap,
          'chapterDownloads': core.chapterDownloads,
          'conversionQueue': core.conversionQueue,
        }),
        greaterThan(0),
      );
    },
    skip: library == null
        ? 'Provide an explicitly built converter-ffi library'
        : false,
  );
}
