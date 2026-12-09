import 'package:flutter/foundation.dart';

import '../conversion/converter_core_json.dart';

/// Whether the book shown at app launch starts playing by itself
/// (AUTO-RESUME-PLAYBACK-ON-OPEN-20261209). converter-core decides; this only asks it.
class AutoStartOnOpen {
  AutoStartOnOpen._();

  static bool _coldOpenPending = true;

  /// True once per process: the first book screen after launch. A later foreground return or
  /// a book opened from the library is not a cold open.
  static bool takeColdOpen() {
    final pending = _coldOpenPending;
    _coldOpenPending = false;
    return pending;
  }

  @visibleForTesting
  static void resetColdOpen() => _coldOpenPending = true;

  /// The setting before the listener chose, as converter-core names it.
  static bool defaultEnabled([ConverterCoreJson? core]) => false;

  /// True when playback should start now. The play path of the reader seeks to the saved
  /// place before it plays, so the restored seek has landed by construction.
  static bool shouldStart({
    ConverterCoreJson? core,
    required bool? enabled,
    required bool coldOpen,
    required ({int chapter, double seconds})? saved,
    required int firstChapterIndex,
    required int? lastChapterIndex,
    double? savedChapterSeconds,
    bool playing = false,
    bool otherAudioPlaying = false,
  }) => false;
}
