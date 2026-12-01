// The iPhone 16e app is the reference: its player offers PlaybackRate.primaryRates.
import 'dart:io';

import 'package:flutter_app/models/playback_speeds.dart';
import 'package:flutter_test/flutter_test.dart';

List<double> _iosRates() {
  final source = File(
    '../ios/EpubToMp3/EpubToMp3/Features/Playback/Services/PlaybackRate.swift',
  ).readAsStringSync();
  final names = RegExp(
    r'primaryRates: \[PlaybackRate\] = \[([^\]]*)\]',
  ).firstMatch(source)!.group(1)!.split(',').map((n) => n.trim().substring(1));
  return [
    for (final name in names)
      double.parse(
        RegExp('case $name = ([0-9.]+)').firstMatch(source)!.group(1)!,
      ),
  ];
}

void main() {
  test('the speed menu offers exactly the 16e rates', () {
    expect(kPlaybackSpeeds, _iosRates());
  });

  test('no player menu keeps its own speed list', () {
    for (final file in [
      'lib/views/full_player_sheet.dart',
      'lib/views/mini_player_bar.dart',
    ]) {
      expect(
        File(file).readAsStringSync(),
        isNot(contains('0.5, 0.75, 1.0')),
        reason: file,
      );
    }
  });
}
