import 'dart:io';

import 'package:flutter_app/features/library/desktop_library_backup.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

/// Stands in for converter-core's restore plan (tested in Rust): the Flutter side only applies it.
Map<String, dynamic> _plan(Map<String, dynamic> request) {
  final manifest = request['manifest'] as Map;
  final known = (request['existingBookIds'] as List).cast<String>();
  final local = (request['existingSettingKeys'] as List).cast<String>();
  final books = <Map<String, dynamic>>[];
  final positions = <String, dynamic>{};
  for (final entry in (manifest['books'] as List).cast<Map>()) {
    final id = entry['id'] as String;
    if (known.contains(id)) continue;
    books.add({'id': id, 'entry': entry, 'archivePath': entry['filePath']});
    final saved = (manifest['positions'] as Map)[id];
    if (saved != null) positions[id] = saved;
  }
  return {
    'books': books,
    'skipped': <Object>[],
    'positions': positions,
    'settings': {
      for (final e in (manifest['settings'] as Map).entries)
        if (!local.contains(e.key)) e.key: e.value,
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final contract = FakeConverterCoreJson().libraryBookBackupExclusion;

  test(
    'restores books, positions and settings from a backup archive',
    () async {
      SharedPreferences.setMockInitialValues({});
      final source = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('library-restore-');
      addTearDown(() => root.delete(recursive: true));
      final library = LibraryStore(
        prefs: source,
        backupExclusionContract: contract,
      );
      addTearDown(library.dispose);
      final epub = await library.importBook(
        (await File('${root.path}/poem.epub').writeAsString('epub body')).path,
      );
      final pdf = await library.importBook(
        (await File('${root.path}/paper.pdf').writeAsString('pdf body')).path,
      );
      await source.setString('readerTheme', 'sepia');
      await source.setDouble('audioRate', 1.5);
      await source.setInt('readPos_ch_${epub.id}', 5);
      await source.setDouble('resume:book:${epub.id}:position', 18.5);
      await source.setInt('reader.pdf.page.${pdf.id}', 21);
      final target = await Directory('${root.path}/backup').create();
      final archive = await DesktopLibraryBackup(
        library: library,
        preferences: source,
      ).writeTo(target);

      // A fresh install that already chose its own theme.
      SharedPreferences.setMockInitialValues({'readerTheme': 'dark'});
      final fresh = await SharedPreferences.getInstance();
      final empty = LibraryStore(
        prefs: fresh,
        backupExclusionContract: contract,
      );
      addTearDown(empty.dispose);
      final booksDir = await Directory('${root.path}/restored').create();
      final result = await DesktopLibraryBackup(
        library: empty,
        preferences: fresh,
        restorePlan: _plan,
      ).restoreFrom(archive, booksDir);

      expect(result.restored, 2);
      expect(empty.books.map((b) => b.id), unorderedEquals([epub.id, pdf.id]));
      expect(
        await File(empty.books.firstWhere((b) => b.id == epub.id).filePath)
            .readAsString(),
        'epub body',
      );
      expect(fresh.getInt('readPos_ch_${epub.id}'), 5);
      expect(fresh.getDouble('resume:book:${epub.id}:position'), 18.5);
      expect(fresh.getInt('reader.pdf.page.${pdf.id}'), 21);
      expect(fresh.getDouble('audioRate'), 1.5);
      expect(
        fresh.getString('readerTheme'),
        'dark',
        reason: 'local setting wins',
      );
    },
  );

  test(
    'without converter-core the restore refuses instead of guessing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final library = LibraryStore(
        prefs: prefs,
        backupExclusionContract: contract,
      );
      addTearDown(library.dispose);
      final backup = DesktopLibraryBackup(
        library: library,
        preferences: prefs,
        restorePlan: (_) => null,
      );
      final root = await Directory.systemTemp.createTemp('library-restore-');
      addTearDown(() => root.delete(recursive: true));
      final archive = await backup.writeTo(root);
      await expectLater(
        backup.restoreFrom(archive, root),
        throwsA(isA<UnsupportedError>()),
      );
    },
  );
}
