import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'local_audio_storage_screen.dart';

/// Recoverable storage pressure failure. Existing downloads remain untouched
/// until the user explicitly removes them from storage management.
class StoragePressureException implements Exception {
  const StoragePressureException([this.detail]);
  final String? detail;

  @override
  String toString() => detail == null
      ? 'StoragePressureException'
      : 'StoragePressureException: $detail';
}

final _insufficientSpacePattern = RegExp(
  r'no space left on device|not enough space|insufficient[\s_-]*space|disk full|enospc|storage is full',
  caseSensitive: false,
);

/// True when [error] represents a full-disk / insufficient-storage condition.
bool isInsufficientStorageError(Object error) {
  if (error is StoragePressureException) return true;
  if (error is FileSystemException) {
    final code = error.osError?.errorCode;
    // POSIX ENOSPC (28), Windows ERROR_HANDLE_DISK_FULL (39) and ERROR_DISK_FULL (112).
    if (code == 28 || code == 39 || code == 112) return true;
  }
  return _insufficientSpacePattern.hasMatch(error.toString());
}

/// Presents the iPhone 16e insufficient-storage alert and lets the user jump
/// directly to book download management.
Future<void> showInsufficientStorageAlert(
  BuildContext context, {
  WidgetBuilder? manageDownloadsBuilder,
}) async {
  final t = AppLocalizations.of(context)!;
  final openManager = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(t.insufficientStorageTitle),
      content: Text(t.insufficientStorageMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(t.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(t.manageDownloads),
        ),
      ],
    ),
  );
  if (openManager != true || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: manageDownloadsBuilder ?? (_) => const LocalAudioStorageScreen(),
    ),
  );
}
