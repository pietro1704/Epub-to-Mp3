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

  test(
    'restores the Auto Backup archive into an empty library before any write',
    () async {
      final book = File('${root.path}/poem.epub')..writeAsStringSync('epub');
      await library.importBook(book.path);
      await refresher.refresh(AppLifecycleState.paused);
      final saved = archive().readAsBytesSync();

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fresh = LibraryStore(prefs: prefs);
      addTearDown(fresh.dispose);
      final restored = <String>[];
      final restoring = _RestoringBackup(fresh, prefs, restored);
      final next = AndroidAutoBackupRefresher(
        backup: restoring,
        directory: () async => Directory('${root.path}/auto-backup'),
        booksDirectory: () async => Directory('${root.path}/restored'),
      );
      addTearDown(next.dispose);

      await next.restoreIfLibraryEmpty();
      await next.refresh(AppLifecycleState.paused);

      expect(restored, [archive().path]);
      expect(
        restoring.events,
        ['restore', 'write'],
        reason:
            'the archive is restored before an empty library can replace it',
      );
      expect(saved, isNotEmpty);
    },
  );

  test('a library with books is never restored over', () async {
    final book = File('${root.path}/poem.epub')..writeAsStringSync('epub');
    await library.importBook(book.path);
    await refresher.refresh(AppLifecycleState.paused);
    final restored = <String>[];
    final prefs = await SharedPreferences.getInstance();
    final next = AndroidAutoBackupRefresher(
      backup: _RestoringBackup(library, prefs, restored),
      directory: () async => Directory('${root.path}/auto-backup'),
      booksDirectory: () async => Directory('${root.path}/restored'),
    );
    addTearDown(next.dispose);
    await next.restoreIfLibraryEmpty();
    expect(restored, isEmpty);
  });
}

class _RestoringBackup extends DesktopLibraryBackup {
  _RestoringBackup(this.store, SharedPreferences preferences, this.restored)
    : super(library: store, preferences: preferences);

  final LibraryStore store;
  final List<String> restored;
  final events = <String>[];
  var _count = 0;

  @override
  Future<LibraryRestoreResult> restoreFrom(
    File archive,
    Directory books,
  ) async {
    restored.add(archive.path);
    events.add('restore');
    _count++;
    return LibraryRestoreResult(restored: _count, skipped: 0);
  }

  @override
  Future<File> writeTo(Directory directory) async {
    events.add('write');
    return super.writeTo(directory);
  }
}
