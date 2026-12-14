import 'dart:io';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:cross_file/cross_file.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/features/library/desktop_library_backup.dart';
import 'package:flutter_app/features/settings/desktop_backup_settings.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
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

  testWidgets('Restore from backup applies the chosen archive', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final picker = _FolderPicker();
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final library = LibraryStore(prefs: prefs);
    addTearDown(library.dispose);
    final backup = _RecordingBackup(library, prefs);
    final support = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('restore-support-'),
    ))!;
    addTearDown(() => support.deleteSync(recursive: true));
    PathProviderPlatform.instance = _SupportPaths(support.path);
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
    await tester.runAsync(() async {
      await tester.tap(find.text('Restore from backup'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();

    expect(backup.restored, [
      Uri.file('/picked/${_FolderPicker.selectedFile}').toFilePath(),
    ]);
    expect(find.text('2 books restored.'), findsOneWidget);
  });
}

class _FolderPicker extends FilePickerPlatform {
  static const selectedFile = 'EpubToMp3 Backup.zip';

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _PickedFile();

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
  final restored = <String>[];

  @override
  Future<LibraryRestoreResult> restoreFrom(
    File archive,
    Directory books,
  ) async {
    restored.add(archive.path);
    return const LibraryRestoreResult(restored: 2, skipped: 0);
  }

  @override
  Future<File> writeTo(Directory directory) async {
    destinations.add(directory.path);
    return File('${directory.path}/${DesktopLibraryBackup.fileName}');
  }
}

final class _PickedFile extends PlatformFile {
  @override
  String get name => _FolderPicker.selectedFile;

  @override
  Uri get uri => Uri.file('/picked/${_FolderPicker.selectedFile}');

  @override
  XFile get xFile => XFile(path!);

  @override
  int? lengthSync() => 0;

  @override
  Future<int?> length() async => 0;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);

  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _SupportPaths extends PathProviderPlatform {
  _SupportPaths(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}
