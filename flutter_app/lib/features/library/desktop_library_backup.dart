import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage/library_store.dart';

/// A portable copy of library books, saved positions and app preferences.
class DesktopLibraryBackup {
  DesktopLibraryBackup({
    required this._library,
    required this._preferences,
  });

  static const fileName = 'EpubToMp3 Backup.zip';
  static const _format = 'epubtomp3-library-backup';
  static const _manifestName = 'manifest.json';
  static final _bookId = RegExp(r'^[a-f0-9]{32}$');
  static const _extensions = ['epub', 'pdf'];

  // Only app preferences with portable meaning. Never export the raw
  // preferences store, file locations, migrations or cache records.
  static const _settings = [
    'audioRate',
    'languageModelChoices.v1',
    'library.requestedColumns.v1',
    'library.sortMode.v1',
    'offlineCacheBudgetBytes',
    'offlineCacheTTLSeconds',
    'pageTurnStyle',
    'playbackResumeRewindLongSeconds',
    'playbackResumeRewindMicroSeconds',
    'playbackResumeRewindShortSeconds',
    'readerAudioTracking',
    'readerAutoScroll',
    'readerColumnWidth',
    'readerCustomColors',
    'readerFontFamily',
    'readerFontSize',
    'readerLayout',
    'readerLineSpacing',
    'readerMargin',
    'readerOverrideAlignment',
    'readerOverrideFontFamily',
    'readerOverrideFontSize',
    'readerOverrideLineSpacing',
    'readerShowPageNumbers',
    'readerTextAlignment',
    'readerTheme',
    'remoteButtonMode',
    'resumePlaybackOnOpen',
    'seekBackwardSeconds',
    'seekForwardSeconds',
    'ttsPreferences',
    'wpm',
  ];

  final LibraryStore _library;
  final SharedPreferences _preferences;

  Future<File> writeTo(Directory directory) async {
    if (_library.loadError != null) {
      throw StateError('Cannot back up an unreadable library index');
    }
    final files = <({String source, String name})>[];
    final entries = <Map<String, dynamic>>[];
    final positions = <String, Map<String, Object>>{};
    for (final book in _library.books) {
      final extension = _extensions.firstWhere(
        (extension) => book.filePath.toLowerCase().endsWith('.$extension'),
        orElse: () => '',
      );
      if (extension.isEmpty) continue;
      final excluded = _library.isBookExcludedFromBackup(book);
      if (excluded == null) {
        throw UnsupportedError('This converter does not support book backups');
      }
      if (excluded) continue;
      if (!_bookId.hasMatch(book.id)) {
        throw FormatException('Invalid library book ID', book.id);
      }
      final name = 'books/${book.id}.$extension';
      files.add((source: book.filePath, name: name));
      entries.add(
        book.toJson()
          ..['filePath'] = name
          ..remove('coverBase64')
          ..remove('lastJobId')
          ..remove('cachedOffline')
          ..remove('excludedFromBackup'),
      );
      final saved = _positions(book.id);
      if (saved.isNotEmpty) positions[book.id] = saved;
    }
    final manifest = jsonEncode({
      'format': _format,
      'version': 1,
      'books': entries,
      'positions': positions,
      'settings': _readPreferences({for (final key in _settings) key: key}),
    });
    return _writeArchive(directory, files, manifest);
  }

  Map<String, Object> _positions(String bookId) => _readPreferences({
    'readingChapterIndex': 'readPos_ch_$bookId',
    'readingPageIndex': 'readPos_pg_$bookId',
    'pdfPageNumber': 'reader.pdf.page.$bookId',
    'readingSourceChapter': 'readPos_sourceChapter_$bookId',
    'readingSourceOffset': 'readPos_offset_$bookId',
    'listeningChapterIndex': 'resume:book:$bookId:chapter',
    'listeningSeconds': 'resume:book:$bookId:position',
    'listeningTextOffset': 'resume:book:$bookId:textOffset',
    'listeningHeardAt': 'resume:book:$bookId:heardAt',
    'listeningMovedAfterPause': 'resume:book:$bookId:movedAfterPause',
  });

  Map<String, Object> _readPreferences(Map<String, String> keys) => {
    for (final key in keys.entries)
      if (_preferences.get(key.value) case final Object value) key.key: value,
  };
}

Future<File> _writeArchive(
  Directory directory,
  List<({String source, String name})> books,
  String manifest,
) => Isolate.run(() async {
  final destination = File(
    '${directory.path}${Platform.pathSeparator}${DesktopLibraryBackup.fileName}',
  );
  final type = await FileSystemEntity.type(
    destination.path,
    followLinks: false,
  );
  if (type != FileSystemEntityType.notFound &&
      (type != FileSystemEntityType.file || !_isLibraryBackup(destination))) {
    throw FileSystemException(
      'Another file uses the backup name',
      destination.path,
    );
  }
  final staging = await directory.createTemp('.epubtomp3-backup-');
  try {
    final draft = File(
      '${staging.path}${Platform.pathSeparator}${DesktopLibraryBackup.fileName}',
    );
    final encoder = ZipFileEncoder()
      ..create(draft.path, level: ZipFileEncoder.store);
    try {
      for (final book in books) {
        final input = InputFileStream(book.source);
        try {
          encoder.addArchiveFile(ArchiveFile.stream(book.name, input));
        } finally {
          await input.close();
        }
      }
      encoder.addArchiveFile(
        ArchiveFile.string(DesktopLibraryBackup._manifestName, manifest),
      );
    } finally {
      await encoder.close();
    }
    return await draft.rename(destination.path);
  } finally {
    await staging.delete(recursive: true);
  }
});

bool _isLibraryBackup(File file) {
  final input = InputFileStream(file.path);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final entry = archive.find(DesktopLibraryBackup._manifestName);
    if (entry == null) return false;
    final manifest = jsonDecode(utf8.decode(entry.content));
    return manifest is Map &&
        manifest['format'] == DesktopLibraryBackup._format &&
        manifest['version'] == 1;
  } on Exception {
    return false;
  } finally {
    input.closeSync();
  }
}
