import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../services/conversion/model_install/model_install_models.dart';

/// Persists explicit model-terms acceptance keyed by `<modelId>:<fingerprint>`,
/// mirroring iPhone 16e `SpeechModelTermsAcceptanceStore`.
class SpeechModelTermsAcceptanceStore {
  const SpeechModelTermsAcceptanceStore(this._prefs);

  static const defaultsKey = 'speechModelAcceptedTerms.v1';

  final SharedPreferences _prefs;

  Set<String> get _accepted =>
      (_prefs.getStringList(defaultsKey) ?? const <String>[]).toSet();

  static String _identity(String modelId, String fingerprint) =>
      '$modelId:$fingerprint';

  static bool requiresAcceptance(Map<String, dynamic> model) {
    final licence = model['licence'];
    return licence is Map && licence['requires_acceptance'] == true;
  }

  static String? termsFingerprint(Map<String, dynamic> model) {
    final licence = model['licence'];
    final fingerprint = licence is Map ? licence['terms_fingerprint'] : null;
    return fingerprint is String && fingerprint.isNotEmpty ? fingerprint : null;
  }

  static String? evidenceUrl(Map<String, dynamic> model) {
    final licence = model['licence'];
    final url = licence is Map ? licence['evidence_url'] : null;
    return url is String && url.isNotEmpty ? url : null;
  }

  bool isAccepted(String modelId, String? fingerprint) {
    if (fingerprint == null || fingerprint.isEmpty) return false;
    return _accepted.contains(_identity(modelId, fingerprint));
  }

  Future<void> accept(String modelId, String fingerprint) async {
    final next = _accepted..add(_identity(modelId, fingerprint));
    await _prefs.setStringList(defaultsKey, next.toList()..sort());
  }

  Future<void> revoke(String modelId, String fingerprint) async {
    final next = _accepted..remove(_identity(modelId, fingerprint));
    await _prefs.setStringList(defaultsKey, next.toList()..sort());
  }
}

/// Formats decimal byte sizes like Apple's `ByteCountFormatter(..., countStyle: .file)`.
String formatModelBytes(int bytes) {
  final safe = bytes < 0 ? 0 : bytes;
  if (safe >= 1000 * 1000 * 1000) {
    final gb = safe / (1000 * 1000 * 1000);
    return '${gb == gb.roundToDouble() ? gb.toStringAsFixed(0) : gb.toStringAsFixed(1)} GB';
  }
  if (safe >= 1000 * 1000) {
    final mb = safe / (1000 * 1000);
    return '${mb == mb.roundToDouble() ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1)} MB';
  }
  if (safe >= 1000) {
    final kb = safe / 1000;
    return '${kb == kb.roundToDouble() ? kb.toStringAsFixed(0) : kb.toStringAsFixed(1)} KB';
  }
  return '$safe B';
}

/// Maps catalog `installation.state` / `readiness.state` to iPhone 16e `settings.modelState.*`.
String? modelInstallationStateLabel(
  AppLocalizations t,
  Map<String, dynamic> model,
) {
  final installation = model['installation'];
  final state = installation is Map ? installation['state'] : null;
  if (state is! String) return null;
  final base = switch (state) {
    'not_inspected' => t.modelStateNotInspected,
    'not_applicable' => t.modelStateNotInstallable,
    'missing' => t.modelStateNotInstalled,
    'corrupted' => t.modelStateCorrupted,
    'stale_revision' => t.modelStateUpdateRequired,
    'installed' => t.modelStateInstalled,
    _ => null,
  };
  if (base == null || state != 'installed') return base;
  final readiness = model['readiness'];
  final readyState = readiness is Map ? readiness['state'] : null;
  if (readyState == 'unavailable') {
    return '$base · ${t.modelStateUnavailable}';
  }
  return base;
}

/// Maps structured Rust `ModelInstallFailure` to iPhone 16e `settings.modelInstall.*`.
String modelInstallFailureLabel(
  AppLocalizations t,
  ModelInstallFailure failure,
) {
  switch (failure.kind) {
    case 'insufficient_space':
      final required = failure.requiredBytes;
      final available = failure.availableBytes;
      if (required == null || available == null) {
        return failure.message.trim().isNotEmpty
            ? failure.message
            : t.modelInstallFailed;
      }
      return t.modelInstallInsufficientSpace(
        formatModelBytes(required),
        formatModelBytes(available),
      );
    case 'checksum_mismatch':
    case 'verification_failed':
      return t.modelInstallVerificationFailed;
    case 'http_failure':
    case 'transport_failed':
    case 'transport_start_failed':
    case 'transport_write_failed':
      return t.modelInstallDownloadFailed;
    case 'cancelled':
      return t.modelInstallCancelled;
    default:
      return t.modelInstallFailed;
  }
}

/// The text under an installing row, per stage (iPhone `settings.modelInstall.*`).
String modelInstallStageLabel(AppLocalizations t, ModelInstallEvent? event) {
  if (event == null) return t.modelInstallPreparing;
  final failure = event.failure;
  if (failure != null) return modelInstallFailureLabel(t, failure);
  return switch (event.stage) {
    ModelInstallStage.preflight => t.modelInstallPreparing,
    ModelInstallStage.downloading => _downloadingLabel(t, event),
    ModelInstallStage.verifying => t.modelInstallVerifying,
    ModelInstallStage.publishing => t.modelInstallPublishing,
    ModelInstallStage.completed => t.modelInstallCompleted,
    ModelInstallStage.cancelled => t.modelInstallCancelled,
    ModelInstallStage.failed => t.modelInstallFailed,
  };
}

/// Shows the iPhone 16e model-terms acceptance dialog when [model] requires
/// acceptance for its current terms fingerprint. Returns true when installation
/// may proceed (already accepted, not required, or just accepted).
Future<bool> confirmModelTermsIfNeeded(
  BuildContext context, {
  required Map<String, dynamic> model,
  required SpeechModelTermsAcceptanceStore terms,
  String? licenceLabel,
}) async {
  if (!SpeechModelTermsAcceptanceStore.requiresAcceptance(model)) return true;
  final id = model['id'] as String;
  final fingerprint = SpeechModelTermsAcceptanceStore.termsFingerprint(model);
  if (fingerprint == null) return false;
  if (terms.isAccepted(id, fingerprint)) return true;
  final t = AppLocalizations.of(context)!;
  final url = SpeechModelTermsAcceptanceStore.evidenceUrl(model);
  final details = [
    t.modelInstallTermsRequired,
    ?licenceLabel,
    ?url,
  ].join('\n');
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t.modelTermsAcceptTitle),
      content: Text(details),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(t.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(t.modelTermsAccept),
        ),
      ],
    ),
  );
  if (accepted != true) return false;
  await terms.accept(id, fingerprint);
  return true;
}

String _downloadingLabel(AppLocalizations t, ModelInstallEvent event) {
  final percent = event.bytesTotal > 0
      ? (event.bytesCompleted * 100 ~/ event.bytesTotal).clamp(0, 100)
      : 0;
  final speed = event.bytesPerSecond;
  final eta = event.etaSeconds;
  if (speed == null || speed <= 0 || eta == null || !eta.isFinite) {
    return t.modelInstallDownloading(percent);
  }
  return t.modelInstallDownloadingDetail(
    percent,
    _formatSpeedBytes(speed),
    _formatEta(eta),
  );
}

String _formatSpeedBytes(double bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes;
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

String _formatEta(double seconds) {
  final total = seconds.ceil().clamp(1, 1 << 31);
  final hours = total ~/ 3600;
  final minutes = total % 3600 ~/ 60;
  final rest = total % 60;
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m ${rest}s';
  return '${rest}s';
}
