import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'embedded_converter.dart';
import 'model_install/model_install_models.dart';

/// One voice Rust asks the client to download by itself on first launch
/// (`converter_tts_first_launch_models_json_v1`, PIPER-AUTO-INSTALL-DEVICE-LANGUAGE).
@immutable
class FirstLaunchVoice {
  const FirstLaunchVoice({
    required this.language,
    required this.modelId,
    this.downloadBytes = 0,
    this.licenceId,
    this.attribution,
  });

  factory FirstLaunchVoice.fromJson(Map<String, dynamic> json) =>
      FirstLaunchVoice(
        language: json['language'] as String,
        modelId: json['model_id'] as String,
        downloadBytes: (json['download_bytes'] as num?)?.toInt() ?? 0,
        licenceId: json['licence_id'] as String?,
        attribution: json['attribution'] as String?,
      );

  static List<FirstLaunchVoice> parseAll(String json) => [
    for (final item in (jsonDecode(json) as Map)['models'] as List)
      FirstLaunchVoice.fromJson(Map<String, dynamic>.from(item as Map)),
  ];

  final String language;
  final String modelId;
  final int downloadBytes;
  final String? licenceId;

  /// The credit line the licence requires wherever the voice is offered.
  final String? attribution;
}

/// A converter whose Rust library exports the first-launch plan. A converter without it (a Rust
/// that predates it) installs nothing by itself.
abstract interface class FirstLaunchVoicesCapable {
  bool get supportsFirstLaunchVoices;

  Future<List<FirstLaunchVoice>> firstLaunchVoices({
    required List<String> deviceLanguages,
    required List<String> installedModelIds,
    required String platform,
    int? androidApi,
  });
}

const firstLaunchVoicesKey = 'firstLaunchVoices.v1';

/// Downloads the ideal Piper voice of each device language, once per voice. Rust owns which voice
/// and which licences qualify; this only runs the existing installer and reports progress. A voice
/// that installed (or that the user later removes) is never fetched again by this path; a failed
/// download is retried at the next launch. Returns the voices that installed.
Future<List<FirstLaunchVoice>> runFirstLaunchVoices({
  required EmbeddedConverter converter,
  required SharedPreferences prefs,
  required String root,
  required List<String> deviceLanguages,
  required List<String> installedModelIds,
  required String platform,
  int? androidApi,
  void Function(FirstLaunchVoice voice, ModelInstallEvent event)? onProgress,
}) async {
  if (converter is! FirstLaunchVoicesCapable) return const [];
  final capable = converter as FirstLaunchVoicesCapable;
  if (!capable.supportsFirstLaunchVoices) return const [];
  final tried = (prefs.getStringList(firstLaunchVoicesKey) ?? const <String>[])
      .toSet();
  final plan = await capable.firstLaunchVoices(
    deviceLanguages: deviceLanguages,
    installedModelIds: installedModelIds,
    platform: platform,
    androidApi: androidApi,
  );
  final installed = <FirstLaunchVoice>[];
  for (final voice in plan.where((v) => !tried.contains(v.modelId))) {
    ModelInstallEvent? last;
    try {
      await for (final event in converter.installTtsModelWithProgress(
        modelId: voice.modelId,
        root: root,
      )) {
        last = event;
        onProgress?.call(voice, event);
      }
    } on Object catch (error) {
      debugPrint('First-launch voice ${voice.modelId} failed: $error');
    }
    if (last?.stage == ModelInstallStage.completed) {
      installed.add(voice);
      tried.add(voice.modelId);
      await prefs.setStringList(firstLaunchVoicesKey, tried.toList()..sort());
    }
  }
  return installed;
}
