import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_app/features/library/android_auto_backup_refresher.dart';
import 'package:flutter_app/features/library/desktop_library_backup.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late LibraryStore library;
  late AndroidAutoBackupRefresher refresher;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    root = await Directory.systemTemp.createTemp('android-auto-backup-');
    addTearDown(() => root.delete(recursive: true));
    library = LibraryStore(
      prefs: prefs,
      backupExclusionContract:
          FakeConverterCoreJson().libraryBookBackupExclusion,
    );
    addTearDown(library.dispose);
    refresher = AndroidAutoBackupRefresher(
      backup: DesktopLibraryBackup(library: library, preferences: prefs),
      directory: () async => Directory('${root.path}/auto-backup'),
    );
    addTearDown(refresher.dispose);
  });

  File archive() =>
      File('${root.path}/auto-backup/${DesktopLibraryBackup.fileName}');

  test(
    'writes the library archive when the app leaves the foreground',
    () async {
      final book = File('${root.path}/poem.epub')..writeAsStringSync('epub');
      await library.importBook(book.path);

      await refresher.refresh(AppLifecycleState.paused);
      expect(archive().existsSync(), isTrue);

      archive().deleteSync();
      await refresher.refresh(AppLifecycleState.resumed);
      expect(
        archive().existsSync(),
        isFalse,
        reason: 'only a background move writes',
      );
    },
  );

  test('a failed refresh never throws into the app', () async {
    final broken = AndroidAutoBackupRefresher(
      backup: DesktopLibraryBackup(
        library: library,
        preferences: await SharedPreferences.getInstance(),
      ),
      directory: () async => throw const FileSystemException('no storage'),
    );
    addTearDown(broken.dispose);
    await broken.refresh(AppLifecycleState.paused);
  });
}
