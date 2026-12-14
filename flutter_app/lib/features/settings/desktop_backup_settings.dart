import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../state/providers.dart';
import '../library/android_auto_backup_refresher.dart';
import '../library/desktop_library_backup.dart';
import '../library/library_screen.dart';

final desktopLibraryBackupProvider = Provider<DesktopLibraryBackup>((ref) {
  return DesktopLibraryBackup(
    library: ref.watch(libraryStoreProvider),
    preferences: ref.watch(sharedPrefsProvider),
  );
});

/// Keeps the archive Android Auto Backup uploads current while the app is open.
final androidAutoBackupProvider = Provider<AndroidAutoBackupRefresher>((ref) {
  final refresher = AndroidAutoBackupRefresher(
    backup: ref.read(desktopLibraryBackupProvider),
    directory: () async {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/auto-backup');
    },
    booksDirectory: () async {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/restored-books');
    },
  );
  unawaited(refresher.restoreIfLibraryEmpty());
  ref.onDispose(refresher.dispose);
  return refresher;
});

class DesktopBackupSettings extends ConsumerStatefulWidget {
  const DesktopBackupSettings({super.key});

  @override
  ConsumerState<DesktopBackupSettings> createState() =>
      _DesktopBackupSettingsState();
}

class _DesktopBackupSettingsState extends ConsumerState<DesktopBackupSettings> {
  static const _folderKey = 'desktopBackupFolder';
  bool _busy = false;

  Future<String?> _chooseFolder() async {
    final t = AppLocalizations.of(context)!;
    final preferences = ref.read(sharedPrefsProvider);
    final chosen = await FilePicker.getDirectoryPath(
      dialogTitle: t.chooseBackupFolder,
      initialDirectory: preferences.getString(_folderKey),
    );
    if (chosen != null && !await preferences.setString(_folderKey, chosen)) {
      throw StateError('Could not save backup folder');
    }
    return chosen;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final t = AppLocalizations.of(context)!;
    setState(() => _busy = true);
    try {
      await action();
    } on Object {
      if (mounted) _showMessage(t.desktopBackupFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backUpNow() async {
    final folder =
        ref.read(sharedPrefsProvider).getString(_folderKey) ??
        await _chooseFolder();
    if (folder == null || !mounted) return;
    await ref.read(desktopLibraryBackupProvider).writeTo(Directory(folder));
    if (mounted) _showMessage(AppLocalizations.of(context)!.desktopBackupSaved);
  }

  Future<void> _restore() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: AppLocalizations.of(context)!.restoreFromBackup,
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    if (picked == null || !mounted) return;
    final support = await getApplicationSupportDirectory();
    var path = picked.path;
    if (path == null) {
      // A content URI (Android) has no file path: copy the archive first.
      final copy = File('${support.path}/restore-incoming.zip');
      final sink = copy.openWrite();
      await sink.addStream(picked.readAsByteStream());
      await sink.close();
      path = copy.path;
    }
    final books = await Directory('${support.path}/restored-books')
        .create(recursive: true);
    final result = await ref
        .read(desktopLibraryBackupProvider)
        .restoreFrom(File(path), books);
    if (!mounted) return;
    _showMessage(
      AppLocalizations.of(context)!.desktopRestoreDone(result.restored),
    );
  }

  Future<void> _runRestore() async {
    if (_busy) return;
    final t = AppLocalizations.of(context)!;
    setState(() => _busy = true);
    try {
      await _restore();
    } on Object {
      if (mounted) _showMessage(t.desktopRestoreFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final folder = ref.watch(sharedPrefsProvider).getString(_folderKey);
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(t.chooseBackupFolder),
            subtitle: folder == null ? null : Text(folder),
            onTap: _busy ? null : () => _run(_chooseFolder),
          ),
          ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: Text(t.backUpNow),
            trailing: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: _busy ? null : () => _run(_backUpNow),
          ),
          ListTile(
            leading: const Icon(Icons.settings_backup_restore),
            title: Text(t.restoreFromBackup),
            onTap: _busy ? null : _runRestore,
          ),
        ],
      ),
    );
  }
}
