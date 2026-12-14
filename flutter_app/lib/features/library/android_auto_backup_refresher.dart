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
    this._booksDirectory,
  }) {
    WidgetsBinding.instance.addObserver(this);
  }

  final DesktopLibraryBackup _backup;
  final Future<Directory> Function() _directory;
  final Future<Directory> Function()? _booksDirectory;
  Future<void> _last = Future.value();

  /// After Android Auto Backup returns the archive to a fresh install, brings the
  /// library back from it. Runs ahead of every write so an empty library never
  /// replaces the restored archive; a library that already has books is left alone.
  Future<void> restoreIfLibraryEmpty() {
    final books = _booksDirectory;
    if (books == null) return _last;
    return _last = _last.then((_) async {
      try {
        if (!(_backup.libraryIsEmpty)) return;
        final archive = File(
          '${(await _directory()).path}/${DesktopLibraryBackup.fileName}',
        );
        if (!archive.existsSync()) return;
        final target = await books();
        await target.create(recursive: true);
        await _backup.restoreFrom(archive, target);
      } on Object catch (error) {
        debugPrint('Android Auto Backup archive not restored: $error');
      }
    });
  }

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
