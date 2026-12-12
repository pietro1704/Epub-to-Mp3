import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/models/reading_overrides.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/playback_speed_choice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final library = Platform.environment['TTS_TEST_FFI_LIBRARY'];

  test('a speed chosen while a book plays is kept for that book only', () async {
    final bookWrites = <String, double>{};
    final generalWrites = <double>[];
    final applied = <double>[];
    await choosePlaybackSpeed(
      speed: 1.5,
      bookId: 'b1',
      applyToPlayer: (speed) async => applied.add(speed),
      writeBookSpeed: (id, speed) async => bookWrites[id] = speed,
      writeGeneralSpeed: (speed) async => generalWrites.add(speed),
    );
    expect(applied, [1.5]);
    expect(bookWrites, {'b1': 1.5});
    expect(generalWrites, isEmpty);
  });

  test('a speed chosen with no book open becomes the general speed', () async {
    final bookWrites = <String, double>{};
    final generalWrites = <double>[];
    await choosePlaybackSpeed(
      speed: 2.0,
      bookId: null,
      applyToPlayer: (_) async {},
      writeBookSpeed: (id, speed) async => bookWrites[id] = speed,
      writeGeneralSpeed: (speed) async => generalWrites.add(speed),
    );
    expect(generalWrites, [2.0]);
    expect(bookWrites, isEmpty);
  });

  test('converter-core decides the book speed over the general one', () {
    final core = ConverterCoreJson(DynamicLibrary.open(library!));
    ConverterCoreJson.shared = core;
    addTearDown(() => ConverterCoreJson.shared = null);
    const own = ReadingOverrides(audioRate: 1.75);
    expect(own.playbackSpeed(general: 1.0), 1.75);
    expect(ReadingOverrides.none.playbackSpeed(general: 1.25), 1.25);
    final written = ReadingOverrides.none.withPlaybackSpeed(2.5);
    expect(written.audioRate, 2.5);
    expect(ReadingOverrides.fromJson(written.toJson()).audioRate, 2.5);
    expect(ReadingOverrides.fromJson({'audioRate': 1.5}).audioRate, 1.5);
  }, skip: library == null ? 'Set TTS_TEST_FFI_LIBRARY' : false);
}
