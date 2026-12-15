import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../conversion/converter_core_json.dart';

/// Where the "Keep screen on" default lives: converter-core (off).
class KeepScreenOnRule {
  static bool defaultEnabled([ConverterCoreJson? core]) {
    try {
      final options = (core ?? ConverterCoreJson.shared).keepScreenOnOptions();
      return options?['defaultEnabled'] as bool? ?? false;
    } on Object catch (error) {
      debugPrint('Keep screen on options unavailable: $error');
      return false;
    }
  }

  /// converter-core's answer; never holds the screen when the core is unavailable.
  static bool shouldHold({
    required bool enabled,
    required bool readerOpen,
    required bool foreground,
    ConverterCoreJson? core,
  }) {
    try {
      final answer = (core ?? ConverterCoreJson.shared).keepScreenOn({
        'enabled': enabled,
        'readerOpen': readerOpen,
        'foreground': foreground,
      });
      return answer?['hold'] as bool? ?? false;
    } on Object catch (error) {
      debugPrint('Keep screen on check unavailable: $error');
      return false;
    }
  }
}

/// Holds the screen awake while a reader is open in the foreground and the setting is on
/// (KEEP-SCREEN-ON-SETTING-20261214). Owned by the reader screen: [dispose] releases the lock.
class KeepScreenOnHold with WidgetsBindingObserver {
  KeepScreenOnHold({
    required this.isEnabled,
    Future<void> Function(bool hold)? setLock,
    this.core,
  }) : _setLock = setLock ?? ((hold) => WakelockPlus.toggle(enable: hold)) {
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  final bool Function() isEnabled;
  final Future<void> Function(bool hold) _setLock;
  final ConverterCoreJson? core;
  bool _foreground = true;
  bool _open = true;
  bool? _held;

  /// Re-evaluates the rule; call when the setting changes.
  void refresh() {
    final hold = KeepScreenOnRule.shouldHold(
      enabled: _open && isEnabled(),
      readerOpen: _open,
      foreground: _foreground,
      core: core,
    );
    if (hold == _held) return;
    _held = hold;
    _setLock(hold).catchError((Object error) {
      debugPrint('Screen wake lock failed: $error');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    refresh();
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _open = false;
    refresh();
  }
}
