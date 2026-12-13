import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'desktop_library_backup.dart';

/// Keeps the one archive Android Auto Backup uploads current. The backup rules
/// include only this folder, so audio and speech models are never part of it, and
/// books the user excluded stay out through the shared library archive writer.
class AndroidAutoBackupRefresher with WidgetsBindingObserver {
  AndroidAutoBackupRefresher({
    required this._backup,
    required this._directory,
  }) {
    WidgetsBinding.instance.addObserver(this);
  }

  final DesktopLibraryBackup _backup;
  final Future<Directory> Function() _directory;
  Future<void> _last = Future.value();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(refresh(state));
  }

  /// Writes the archive when [state] moves the app out of the foreground.
  Future<void> refresh(AppLifecycleState state) {
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden) {
      return _last;
    }
    // A failure keeps the previous archive; backup must never disturb the app.
    return _last = _last.then((_) async {
      try {
        final directory = await _directory();
        await directory.create(recursive: true);
        await _backup.writeTo(directory);
      } on Object catch (error) {
        debugPrint('Android Auto Backup archive not refreshed: $error');
      }
    });
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}
