import '../../services/conversion/converter_core_json.dart';

/// Keeps the reader paired with the narration: the page shows the spoken
/// sentence. With "follow spoken text" on the page turns by itself (forward and
/// back); a manual page turn suspends that until the user asks to go back to it; the
/// narration showing on the page again does not resume it.
class NarrationPairing {
  bool _suspended = false;

  bool get suspended => _suspended;

  /// The user turned the page (tap, swipe, key).
  void suspendAfterManualTurn() => _suspended = true;

  /// Back to the narrated page, following again.
  void resume() => _suspended = false;

  /// The page to turn to, or null to stay where the reader is (converter-core's
  /// `narration_pairing::follow_target`). Only an explicit [resume] clears the suspension.
  int? targetPage({required int shown, required int? narrated, required bool follow}) =>
      ConverterCoreJson.sharedIfAvailable?.followTargetPage(
        suspended: _suspended,
        shown: shown,
        narrated: narrated,
        follow: follow,
      );

  /// null: nothing is narrated here; otherwise whether the page shows it.
  static bool? paired({required int shown, required int? narrated}) =>
      narrated == null ? null : narrated == shown;
}
