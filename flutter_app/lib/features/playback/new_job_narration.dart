import 'package:flutter/foundation.dart';

import '../../models/tts_catalog.dart';
import '../../models/tts_preferences.dart';
import 'playback_narration_resolver.dart';

/// The narration snapshot of a new local playback job, or why it cannot start yet.
class NewJobNarration {
  const NewJobNarration.ready(this.snapshot) : missing = null, stale = false;
  const NewJobNarration.missing(this.missing) : snapshot = null, stale = false;
  const NewJobNarration.stale() : snapshot = null, missing = null, stale = true;

  final TtsPreferences? snapshot;
  final MissingNarration? missing;

  /// The conversion generation changed while resolving; the caller stops quietly.
  final bool stale;
}

/// One flow for every transport (SHARED-F3): the catalog is optional (an unavailable catalog never
/// blocks listening), Rust resolves the language narration, missing voices are warned about, and new
/// jobs capture their wire identity when the catalog is known.
Future<NewJobNarration> resolveNewJobNarration({
  required TtsPreferences current,
  required TtsPreferences? configured,
  required Future<TtsCatalog> Function() loadCatalog,
  required Future<PlaybackNarration> Function(
    TtsPreferences base,
    int? androidApi,
  )
  resolve,
  required void Function(TtsPreferences base, int? androidApi) warnMissing,
  required bool Function() isCurrent,
}) async {
  TtsCatalog? catalog;
  try {
    catalog = await loadCatalog();
  } catch (error) {
    debugPrint('Listening voice catalog unavailable: $error');
  }
  if (!isCurrent()) return const NewJobNarration.stale();
  var base = configured ?? catalog?.recommendedPreferences ?? current;
  final narration = await resolve(base, catalog?.androidApi);
  if (!isCurrent()) return const NewJobNarration.stale();
  if (narration is MissingNarration) return NewJobNarration.missing(narration);
  if (narration is ResolvedNarration) base = narration.preferences;
  warnMissing(base, catalog?.androidApi);
  return NewJobNarration.ready(catalog?.captureNewPreferences(base) ?? base);
}
