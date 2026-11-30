import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Piper can spend more than a minute on one chunk. The platform players read
/// the live chapter over loopback and must outwait that gap. A synthesis that
/// fails closes the response, so a long read timeout does not hide errors.
/// The native values are not observable on a CI host, so the sources are read.
void main() {
  const slowChunk = Duration(minutes: 5);

  test('Android waits for a slow chunk of a live chapter', () {
    final source = File('android/just_audio_live_chapter.gradle.kts')
        .readAsStringSync();
    final match = RegExp(r'setReadTimeoutMs\(([\d_]+)\)').firstMatch(source)!;
    final timeout = Duration(
      milliseconds: int.parse(match[1]!.replaceAll('_', '')),
    );
    expect(timeout, greaterThanOrEqualTo(slowChunk));
  });

  test('Linux and Windows wait for a slow chunk of a live chapter', () {
    final source = File('lib/services/playback/desktop_audio_backend.dart')
        .readAsStringSync();
    // Both platforms need it: libmpv's own default is 60 seconds.
    expect(source, contains('networkTimeout: liveChapterReadTimeout,'));
    final match = RegExp(
      r'liveChapterReadTimeout = Duration\(minutes: (\d+)\)',
    ).firstMatch(source);
    expect(match, isNotNull);
    expect(Duration(minutes: int.parse(match![1]!)),
        greaterThanOrEqualTo(slowChunk));
  });
}
