import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../features/conversion/converter_core_json.dart';

/// The bounded on-device log (DEVICE-LOGS-BOUNDED-20261214). converter-core owns the file, its
/// rotation and the redaction; this only opens it in the app-private directory and forwards
/// events. Every call is a no-op until [start] succeeds and never throws into the app.
class DeviceLog with WidgetsBindingObserver {
  DeviceLog._();

  static final DeviceLog instance = DeviceLog._();
  static const directoryName = 'device-logs';

  bool _open = false;

  /// Opens the log in [directory] (the app support directory by default) and records launch.
  Future<void> start({Directory? directory}) async {
    if (_open) return;
    try {
      final base = directory ?? await getApplicationSupportDirectory();
      final dir = directory != null ? base.path : '${base.path}/$directoryName';
      _open = ConverterCoreJson.shared.deviceLogOpen(dir, _client);
      if (_open) WidgetsBinding.instance.addObserver(this);
      log('app', 'launch');
    } on Object {
      _open = false;
    }
  }

  /// Records one event. [fields] must not carry book text; the core redacts what it can.
  static void log(
    String component,
    String event, [
    Map<String, Object?> fields = const {},
  ]) {
    final self = instance;
    if (!self._open) return;
    try {
      ConverterCoreJson.shared.deviceLogAppend(component, event, fields);
    } on Object {
      // Logging must never affect the app.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    log('app', 'lifecycle', {'state': state.name});
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      try {
        ConverterCoreJson.shared.deviceLogFlush();
      } on Object {
        // Ignore.
      }
    }
  }

  static String get _client => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.linux => 'linux',
    TargetPlatform.windows => 'windows',
    TargetPlatform.iOS => 'ios',
    TargetPlatform.macOS => 'macos',
    TargetPlatform.fuchsia => 'fuchsia',
  };

  @visibleForTesting
  void resetForTest() {
    if (_open) WidgetsBinding.instance.removeObserver(this);
    _open = false;
  }
}
