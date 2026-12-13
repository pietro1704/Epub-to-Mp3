import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/features/library/desktop_library_backup.dart';
import 'package:flutter_app/features/settings/desktop_backup_settings.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('choosing a folder saves the setting and waits for Back up now', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final picker = _FolderPicker();
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final library = LibraryStore(prefs: prefs);
    addTearDown(library.dispose);
    final backup = _RecordingBackup(library, prefs);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          desktopLibraryBackupProvider.overrideWithValue(backup),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: DesktopBackupSettings()),
        ),
      ),
    );
    await tester.tap(find.text('Choose backup folder'));
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(backup.destinations, isEmpty);
    expect(
      prefs.getString('desktopBackupFolder'),
      _FolderPicker.selectedDirectory,
    );

    await tester.tap(find.text('Back up now'));
    await tester.pumpAndSettle();

    expect(picker.calls, 1);
    expect(backup.destinations, [_FolderPicker.selectedDirectory]);
    expect(find.text('Backup saved.'), findsOneWidget);
  });
}

class _FolderPicker extends FilePickerPlatform {
  static const selectedDirectory = 'selected-backup-folder';
  int calls = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    calls++;
    return selectedDirectory;
  }
}

class _RecordingBackup extends DesktopLibraryBackup {
  _RecordingBackup(LibraryStore library, SharedPreferences preferences)
    : super(library: library, preferences: preferences);

  final destinations = <String>[];

  @override
  Future<File> writeTo(Directory directory) async {
    destinations.add(directory.path);
    return File('${directory.path}/${DesktopLibraryBackup.fileName}');
  }
}
