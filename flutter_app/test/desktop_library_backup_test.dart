import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_app/features/library/desktop_library_backup.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = Platform.environment['EPUB2MP3_BACKUP_TEST_NATIVE'] == '1';
  final contract = native
      ? null
      : FakeConverterCoreJson().libraryBookBackupExclusion;

  late Directory root;
  late Directory target;
  late SharedPreferences prefs;
  late LibraryStore library;
  late DesktopLibraryBackup backup;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    root = await Directory.systemTemp.createTemp('desktop-library-backup-');
    addTearDown(() => root.delete(recursive: true));
    target = await Directory('${root.path}/backup').create();
    library = LibraryStore(prefs: prefs, backupExclusionContract: contract);
    addTearDown(library.dispose);
    backup = DesktopLibraryBackup(library: library, preferences: prefs);
  });

  test('replaces a portable copy of books, positions and settings', () async {
    final epubFile = await File('${root.path}/poem.EPUB').writeAsString('epub');
    final pdfFile = await File('${root.path}/paper.pdf').writeAsString('pdf');
    final epub = await library.importBook(epubFile.path);
    final pdf = await library.importBook(pdfFile.path);
    final audio = await Directory('${root.path}/audiobooks').create();
    final voices = await Directory('${root.path}/tts-models').create();
    await File('${audio.path}/chapter.mp3').writeAsString('generated');
    await File('${voices.path}/voice.onnx').writeAsString('model');
    await prefs.setString('readerTheme', 'sepia');
    await prefs.setDouble('audioRate', 1.5);
    await prefs.setString('secretToken', 'private');
    await prefs.setInt('readPos_ch_${epub.id}', 5);
    await prefs.setInt('readPos_sourceChapter_${epub.id}', 5);
    await prefs.setInt('readPos_offset_${epub.id}', 120);
    await prefs.setInt('reader.pdf.page.${pdf.id}', 21);
    await prefs.setInt('resume:book:${epub.id}:chapter', 5);
    await prefs.setDouble('resume:book:${epub.id}:position', 18.5);
    await prefs.setString('local-conversion.v1:${epub.id}:job', 'generated');

    final file = await backup.writeTo(target);
    final epubName = 'books/${epub.id}.epub';
    final pdfName = 'books/${pdf.id}.pdf';
    final initial = _readArchive(file);
    expect(
      initial.files.map((entry) => entry.name),
      unorderedEquals([epubName, pdfName, 'manifest.json']),
    );
    expect(utf8.decode(initial.find(epubName)!.content), 'epub');
    expect(utf8.decode(initial.find(pdfName)!.content), 'pdf');
    final firstManifest = _manifest(initial);
    expect(firstManifest['version'], 1);
    expect(firstManifest['settings'], {
      'readerTheme': 'sepia',
      'audioRate': 1.5,
    });
    final entries = (firstManifest['books'] as List)
        .cast<Map<String, dynamic>>();
    expect(
      entries.map((entry) => entry['filePath']),
      unorderedEquals([epubName, pdfName]),
    );
    expect(firstManifest['positions'], {
      epub.id: {
        'readingChapterIndex': 5,
        'readingSourceChapter': 5,
        'readingSourceOffset': 120,
        'listeningChapterIndex': 5,
        'listeningSeconds': 18.5,
      },
      pdf.id: {'pdfPageNumber': 21},
    });
    expect(jsonEncode(firstManifest), isNot(contains(root.path)));

    await library.setBookExcludedFromBackup(pdf.id, true);
    final reopened = LibraryStore(
      prefs: prefs,
      backupExclusionContract: contract,
    );
    addTearDown(reopened.dispose);
    final refresh = DesktopLibraryBackup(library: reopened, preferences: prefs);
    final updated = await refresh.writeTo(target);
    expect(updated.path, file.path);
    final updatedArchive = _readArchive(updated);
    expect(
      updatedArchive.files.map((entry) => entry.name),
      unorderedEquals([epubName, 'manifest.json']),
    );
    expect(jsonEncode(_manifest(updatedArchive)), isNot(contains(pdf.id)));

    await reopened.setBookExcludedFromBackup(pdf.id, false);
    final includedAgain = _readArchive(await refresh.writeTo(target));
    expect(includedAgain.find(pdfName), isNotNull);
  });

  test(
    'keeps the previous complete copy if an included book is missing',
    () async {
      final epubFile = await File('${root.path}/gone.epub')
          .writeAsString('epub');
      await library.importBook(epubFile.path);
      final previous = await backup.writeTo(target);
      final expected = await previous.readAsBytes();

      await epubFile.delete();
      await expectLater(
        backup.writeTo(target),
        throwsA(isA<FileSystemException>()),
      );

      expect(await previous.readAsBytes(), expected);
      expect(await target.list().map((entity) => entity.path).toList(), [
        previous.path,
      ]);
    },
  );
}

Archive _readArchive(File file) =>
    ZipDecoder().decodeBytes(file.readAsBytesSync());

Map<String, dynamic> _manifest(Archive archive) =>
    jsonDecode(utf8.decode(archive.find('manifest.json')!.content))
        as Map<String, dynamic>;
