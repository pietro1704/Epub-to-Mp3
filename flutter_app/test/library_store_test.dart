// Parity test for LibraryStore mirror.
import 'dart:io';

import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<File> _tempEpub(String name, List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('lib_store_test_');
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes);
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));
  coverFileTests();

  test('contentHash is stable & 32 hex chars', () async {
    final f = await _tempEpub('a.epub', List.filled(100, 0x42));
    final h = await LibraryStore.contentHash(f.path);
    expect(h.length, 32);
    expect(RegExp(r'^[0-9a-f]+$').hasMatch(h), isTrue);
    expect(h, await LibraryStore.contentHash(f.path));
  });

  test('importBook preserves an incoming display filename', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('copied_123.epub', [1, 2, 3, 4, 5]);
    final book = await store.importBook(
      f.path,
      displayFilename: 'Original Book.epub',
    );
    expect(book.displayFilename, 'Original Book.epub');
  });

  test('importBook dedupes by hash', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('book.epub', [1, 2, 3, 4, 5]);
    final a = await store.importBook(f.path);
    final b = await store.importBook(f.path);
    expect(a.id, b.id);
    expect(store.books.length, 1);
  });

  test('importBook missing file throws', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    expect(
      () => store.importBook('/nope/never.epub'),
      throwsA(isA<LibraryStoreException>()),
    );
  });

  test('persists across rebuilds via SharedPreferences', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('persist.epub', [9, 9, 9]);
    await store.importBook(f.path);
    final reborn = LibraryStore(prefs: prefs);
    expect(reborn.books.length, 1);
    expect(reborn.books.first.displayFilename, 'persist.epub');
  });

  test('remove erases', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('rm.epub', [0]);
    final b = await store.importBook(f.path);
    store.remove(b.id);
    expect(store.books, isEmpty);
  });

  test('openBookFile throws 410 when file vanished', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('gone.epub', [0]);
    final b = await store.importBook(f.path);
    await f.delete();
    expect(
      () => store.openBookFile(b.id),
      throwsA(
        isA<LibraryStoreException>().having((e) => e.code, 'code', 410),
      ),
    );
  });

  test('ensureSupportedBookPath repairs extensionless Android imports', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore(prefs: prefs);
    final f = await _tempEpub('Documento de Pietro', [0x50, 0x4b, 0x03, 0x04]);
    final book = await store.importBook(f.path);

    final repaired = await store.ensureSupportedBookPath(book);

    expect(repaired, endsWith('.epub'));
    expect(await File(repaired).exists(), isTrue);
    expect(book.filePath, repaired);
  });
}

void coverFileTests() {
  group('covers kept as files', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<LibraryStore> storeWithBook(
      SharedPreferences prefs,
      Directory covers,
      String cover,
    ) async {
      final store = LibraryStore(
        prefs: prefs,
        metadataReader: (_) async => EpubMetadata(coverBase64: cover),
      )..useCoverDirectory(covers);
      final file = await _tempEpub('c.epub', [9, 8, 7, 6, 5, 4]);
      await store.importBook(file.path);
      return store;
    }

    test('the stored index does not grow with the cover size', () async {
      final prefs = await SharedPreferences.getInstance();
      final covers = await Directory.systemTemp.createTemp('covers_');
      await storeWithBook(prefs, covers, 'A' * 10);
      final small = prefs.getString('library.books.v1')!.length;

      SharedPreferences.setMockInitialValues({});
      final bigPrefs = await SharedPreferences.getInstance();
      await storeWithBook(bigPrefs, await Directory.systemTemp.createTemp('covers_'), 'A' * 500000);
      final big = bigPrefs.getString('library.books.v1')!.length;

      expect(big, small);
    });

    test('a cover survives a restart and an old inline cover migrates', () async {
      final prefs = await SharedPreferences.getInstance();
      final covers = await Directory.systemTemp.createTemp('covers_');
      final first = await storeWithBook(prefs, covers, 'QUJD');
      final id = first.books.single.id;

      final reopened = LibraryStore(prefs: prefs)..useCoverDirectory(covers);
      expect(reopened.books.single.coverBase64, 'QUJD');

      SharedPreferences.setMockInitialValues({});
      final legacy = await SharedPreferences.getInstance();
      final plain = LibraryStore(
        prefs: legacy,
        metadataReader: (_) async => const EpubMetadata(coverBase64: 'REVG'),
      );
      await plain.importBook((await _tempEpub('d.epub', [1, 1, 2, 3])).path);
      final target = await Directory.systemTemp.createTemp('covers_');
      final upgraded = LibraryStore(prefs: legacy)..useCoverDirectory(target);
      expect(upgraded.books.single.coverBase64, 'REVG');
      expect(legacy.getString('library.books.v1'), isNot(contains('REVG')));
      expect(id, isNotEmpty);
    });
  });
}
