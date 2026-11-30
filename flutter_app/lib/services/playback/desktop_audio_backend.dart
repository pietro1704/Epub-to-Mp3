import 'package:flutter/foundation.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

/// How long a player waits for the next bytes of a live chapter. Piper can
/// spend more than a minute on one chunk; a closed stream still ends at once.
/// Android sets the same value in `android/just_audio_live_chapter.gradle.kts`.
const liveChapterReadTimeout = Duration(minutes: 10);

/// Register the Linux/Windows decoder before any AudioPlayer is constructed.
/// Android keeps its platform player and Apple clients remain native Swift.
void initializeDesktopAudioBackend(TargetPlatform platform) {
  if (!kIsWeb &&
      (platform == TargetPlatform.linux ||
          platform == TargetPlatform.windows)) {
    JustAudioMediaKit.ensureInitialized(
      linux: platform == TargetPlatform.linux,
      windows: platform == TargetPlatform.windows,
      networkTimeout: liveChapterReadTimeout,
    );
  }
}
