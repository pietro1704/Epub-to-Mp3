import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// audio_service resolves its media button icons by name at runtime, so the
// release resource shrinker cannot see them and removes them unless kept.
void main() {
  test('release builds keep the audio_service media button icons', () {
    final keep = File('android/app/src/main/res/raw/keep.xml');

    expect(keep.existsSync(), isTrue, reason: 'missing ${keep.path}');
    expect(keep.readAsStringSync(), contains('@drawable/audio_service_*'));
  });
}
