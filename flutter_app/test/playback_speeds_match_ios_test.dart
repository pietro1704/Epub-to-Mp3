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

  // A8 parity (dd9aab403): the menus read "1.0x", "2.0x", "3.0x"; the 16e shows
  // PlaybackRate.shortLabel ("1x", "2x", "3x", "0.75x").
  test('every speed reads as the 16e shortLabel', () {
    final source = File(
      '../ios/EpubToMp3/EpubToMp3/Features/Playback/Services/PlaybackRate.swift',
    ).readAsStringSync();
    for (final speed in kPlaybackSpeeds) {
      final name = RegExp(
        'case (x[0-9]+) = ${RegExp.escape(speed.toString())}\\b',
      ).firstMatch(source)!.group(1)!;
      final label = RegExp(
        'case \\.$name: return "([^"]+)"',
      ).firstMatch(source)!.group(1)!;
      expect(playbackSpeedLabel(speed), label);
    }
  });

  test('no player shows a raw double as the speed', () {
    for (final file in [
      'lib/features/playback/full_player_sheet.dart',
      'lib/features/playback/mini_player_bar.dart',
    ]) {
      final source = File(file).readAsStringSync();
      expect(source, isNot(contains(r"'${s}x'")), reason: file);
      expect(source, isNot(contains('speed}x')), reason: file);
    }
  });

  test('no player menu keeps its own speed list', () {
    for (final file in [
      'lib/features/playback/full_player_sheet.dart',
      'lib/features/playback/mini_player_bar.dart',
    ]) {
      expect(
        File(file).readAsStringSync(),
        isNot(contains('0.5, 0.75, 1.0')),
        reason: file,
      );
    }
  });
}
