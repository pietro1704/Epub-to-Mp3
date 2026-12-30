import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conversion/converter_core_json.dart';
import 'storage/library_store.dart';

typedef LibraryRestorePlan = Map<String, dynamic>? Function(
  Map<String, dynamic> request,
);

/// What a restore brought back.
class LibraryRestoreResult {
  const LibraryRestoreResult({required this.restored, required this.skipped});
  final int restored;
  final int skipped;
}

/// A portable copy of library books, saved positions and app preferences.
class DesktopLibraryBackup {
  DesktopLibraryBackup({
    required this._library,
    required this._preferences,
    LibraryRestorePlan? restorePlan,
  }) : _restorePlan =
           restorePlan ??
           ((request) => ConverterCoreJson.sharedIfAvailable
               ?.libraryRestorePlan(request));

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
  final LibraryRestorePlan _restorePlan;

  /// Brings books, positions and settings back from [archive]. converter-core
  /// decides what returns (local data wins); this only extracts the books into
  /// [booksDirectory] and stores the planned values. Generated audio and speech
  /// models are not in a backup and are regenerated on demand.
  bool get libraryIsEmpty => _library.books.isEmpty;

  Future<LibraryRestoreResult> restoreFrom(
    File archive,
    Directory booksDirectory,
  ) async {
    if (_library.loadError != null) {
      throw StateError('Cannot restore into an unreadable library index');
    }
    final manifest = await Isolate.run(() => _readManifest(archive.path));
    final plan = _restorePlan({
      'manifest': manifest,
      'existingBookIds': [for (final book in _library.books) book.id],
      'existingSettingKeys': _preferences.getKeys().toList(),
    });
    if (plan == null) {
      throw UnsupportedError(
        'This converter does not support restoring backups',
      );
    }
    final planned = (plan['books'] as List).cast<Map>();
    final extracted = await Isolate.run(
      () => _extractBooks(archive.path, booksDirectory.path, [
        for (final book in planned)
          (id: book['id'] as String, path: book['archivePath'] as String),
      ]),
    );
    var restored = 0;
    var skipped = (plan['skipped'] as List).length;
    for (final book in planned) {
      final id = book['id'] as String;
      final path = extracted[id];
      if (path == null) {
        skipped++;
        continue;
      }
      final imported = await _library.importBook(
        path,
        displayFilename: (book['entry'] as Map)['displayFilename'] as String?,
      );
      if (imported.id != id) {
        // The file does not match the id in the manifest: not the book it claims.
        _library.remove(imported.id);
        await File(path).delete();
        skipped++;
        continue;
      }
      restored++;
      final chosen = (book['entry'] as Map)['chosenCoverBase64'];
      if (chosen is String && _isCover(chosen)) {
        _library.setChosenCover(id, chosen);
      }
      final saved = (plan['positions'] as Map)[id] as Map?;
      if (saved != null) {
        final keys = _positionKeys(id);
        for (final entry in saved.entries) {
          final key = keys[entry.key];
          if (key != null) await _store(key, entry.value);
        }
      }
    }
    for (final entry in (plan['settings'] as Map).entries) {
      await _store(entry.key as String, entry.value);
    }
    return LibraryRestoreResult(restored: restored, skipped: skipped);
  }

  /// A backup is a file anyone can edit: only a bounded JPEG is taken back.
  static bool _isCover(String text) {
    if (text.length > 2 * 1024 * 1024) return false;
    try {
      final bytes = base64Decode(text);
      return bytes.length > 3 && bytes[0] == 0xff && bytes[1] == 0xd8;
    } on FormatException {
      return false;
    }
  }

  Future<void> _store(String key, Object? value) async {
    switch (value) {
      case final bool v:
        await _preferences.setBool(key, v);
      case final int v:
        await _preferences.setInt(key, v);
      case final double v:
        await _preferences.setDouble(key, v);
      case final String v:
        await _preferences.setString(key, v);
      case final List<dynamic> v when v.every((item) => item is String):
        await _preferences.setStringList(key, v.cast<String>());
      default:
        break;
    }
  }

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

  Map<String, Object> _positions(String bookId) =>
      _readPreferences(_positionKeys(bookId));

  static Map<String, String> _positionKeys(String bookId) => {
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
  };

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

Map<String, dynamic> _readManifest(String archivePath) {
  final input = InputFileStream(archivePath);
  try {
    final entry = ZipDecoder()
        .decodeStream(input)
        .find(DesktopLibraryBackup._manifestName);
    if (entry == null) throw const FormatException('Not a library backup');
    final manifest = jsonDecode(utf8.decode(entry.content));
    if (manifest is! Map<String, dynamic>) {
      throw const FormatException('Not a library backup');
    }
    return manifest;
  } finally {
    input.closeSync();
  }
}

/// Writes the planned books next to each other under [directory]; returns id to file.
Future<Map<String, String>> _extractBooks(
  String archivePath,
  String directory,
  List<({String id, String path})> books,
) async {
  final input = InputFileStream(archivePath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final out = <String, String>{};
    for (final book in books) {
      final entry = archive.find(book.path);
      if (entry == null || !entry.isFile) continue;
      final target = File(
        '$directory${Platform.pathSeparator}${book.path.split('/').last}',
      );
      final sink = OutputFileStream(target.path);
      try {
        entry.writeContent(sink);
      } finally {
        await sink.close();
      }
      out[book.id] = target.path;
    }
    return out;
  } finally {
    input.closeSync();
  }
}
