// Mirror of ios/EpubToMp3/EpubToMp3/Services/LibraryStore.swift @ b7c962a
//
// Disk-first library of user-imported EPUBs. Persists a JSON index in
// SharedPreferences under "library.books.v1" (same key as the Swift
// app, so a future bridge could share state). Books are keyed by the
// SHA-256 of their file contents, which survives renames.
//
// Apple-only APIs intentionally NOT mirrored:
//   - security-scoped bookmarks (`startAccessingSecurityScopedResource`)
//     — Flutter targets Linux/Windows/Android only, where the file path
//     remains valid across launches.
//   - EpubMetadataReader / cover extraction is deferred to a callback
//     so this file stays self-contained; tests pass a fake reader.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/book_entity.dart';
import '../../conversion/converter_core_json.dart';

class EpubMetadata {
  final String? title;
  final String? author;
  final String? coverBase64;
  const EpubMetadata({this.title, this.author, this.coverBase64});
}

/// The first page of a PDF as a base64 image; null when it cannot be drawn.
typedef PdfCoverReader = Future<String?> Function(String filePath);
typedef EpubMetadataReader = Future<EpubMetadata> Function(String filePath);
typedef LibraryBackupExclusionContract = Map<String, dynamic>? Function(
  Map<String, dynamic> request,
);

/// One call for many books: the metadata of each path in order, null for a book it cannot read.
typedef LibraryShelfReader = Future<List<EpubMetadata?>> Function(
  List<String> paths,
);

class LibraryStoreException implements Exception {
  final int code;
  final String message;
  const LibraryStoreException(this.code, this.message);
  @override
  String toString() => 'LibraryStoreException($code): $message';
}

class LibraryStore extends ChangeNotifier {
  LibraryStore({
    required this._prefs,
    this.defaultsKey = 'library.books.v1',
    EpubMetadataReader? metadataReader,
    LibraryShelfReader? shelfReader,
    PdfCoverReader? pdfCoverReader,
    LibraryBackupExclusionContract? backupExclusionContract,
  })  : _readPdfCover = pdfCoverReader,
        _readMetadata = metadataReader ?? _defaultMetadata,
        _readShelf = shelfReader,
        _backupExclusionContract = backupExclusionContract ??
            ((request) => ConverterCoreJson.sharedIfAvailable
                ?.libraryBookBackupExclusion(request)) {
    _load();
  }

  final SharedPreferences _prefs;
  final String defaultsKey;
  final EpubMetadataReader _readMetadata;
  final PdfCoverReader? _readPdfCover;
  final LibraryShelfReader? _readShelf;
  final LibraryBackupExclusionContract _backupExclusionContract;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  final List<BookEntity> _books = [];
  String? _loadError;

  List<BookEntity> get books => List.unmodifiable(_books);
  String? get loadError => _loadError;

  bool? isBookExcludedFromBackup(BookEntity book) =>
      _bookBackupExclusion(book)?['excludedFromBackup'] as bool?;

  Future<void> setBookExcludedFromBackup(String bookId, bool excluded) async {
    final book = _books.where((entry) => entry.id == bookId).firstOrNull;
    if (book == null) {
      throw const LibraryStoreException(404, 'Book not found in library');
    }
    final result = _bookBackupExclusion(book, excluded: excluded) ??
        (throw UnsupportedError('This converter does not support book backups'));
    final updated = (result['metadata'] as Map)['excludedFromBackup'];
    final previous = book.excludedFromBackup;
    if (updated == previous) return;
    book.excludedFromBackup = updated;
    try {
      if (!await _persist()) {
        throw StateError('Could not save book backup exclusion');
      }
    } catch (_) {
      book.excludedFromBackup = previous;
      await _prefs.reload();
      rethrow;
    }
    if (!_disposed) notifyListeners();
  }

  Map<String, dynamic>? _bookBackupExclusion(BookEntity book, {bool? excluded}) =>
      _backupExclusionContract({
        'metadata': {
          'id': book.id,
          'excludedFromBackup': ?book.excludedFromBackup,
        },
        'excludedFromBackup': ?excluded,
      });

  static Future<EpubMetadata> _defaultMetadata(String path) async =>
      const EpubMetadata();

  /// Reads every EPUB of the shelf with one batch call and keeps its thumbnail cover (and the
  /// author a book still lacks), persisting and notifying once.
  Future<void> refreshShelf() async {
    final read = _readShelf;
    if (read == null) return;
    final epubs = [
      for (final book in _books)
        if (book.filePath.toLowerCase().endsWith('.epub')) book,
    ];
    var changed = await _drawPdfCovers();
    final metadata = epubs.isEmpty
        ? const <EpubMetadata?>[]
        : await read([for (final book in epubs) book.filePath]);
    for (final (position, book) in epubs.indexed) {
      final meta = position < metadata.length ? metadata[position] : null;
      if (meta == null) continue;
      final cover = meta.coverBase64;
      if (cover != null && cover != book.coverBase64) {
        book.coverBase64 = cover;
        changed = true;
      }
      if (book.author == null && (meta.author?.isNotEmpty ?? false)) {
        book.author = meta.author;
        changed = true;
      }
    }
    if (!changed || _disposed) return;
    _persist();
    notifyListeners();
  }

  /// A PDF shelf card shows page 1, as on the iPhone; a book that cannot be drawn keeps none.
  Future<bool> _drawPdfCovers() async {
    final draw = _readPdfCover;
    if (draw == null) return false;
    var changed = false;
    for (final book in _books.toList()) {
      if (book.coverBase64 != null || !book.filePath.toLowerCase().endsWith('.pdf')) continue;
      try {
        final cover = await draw(book.filePath);
        if (cover == null || _disposed) continue;
        book.coverBase64 = cover;
        changed = true;
      } catch (error) {
        debugPrint('PDF cover unavailable for ${book.filePath}: $error');
      }
    }
    return changed;
  }

  // ---- CRUD --------------------------------------------------------

  /// Import a new book from a picked file path. Returns the resulting
  /// (possibly merged) [BookEntity]. Throws [LibraryStoreException]
  /// when the file is unreadable.
  Future<BookEntity> importBook(String path, {String? displayFilename}) async {
    final file = File(path);
    if (!await file.exists()) {
      throw LibraryStoreException(
        1,
        'Cannot read ${file.uri.pathSegments.last}. The file is missing or unreadable.',
      );
    }
    final String id;
    try {
      id = await contentHash(path);
    } catch (e) {
      throw LibraryStoreException(2, 'Failed to hash $path: $e');
    }
    final filename = displayFilename?.trim().isNotEmpty == true
        ? displayFilename!.trim()
        : file.uri.pathSegments.last;
    final meta = await _readMetadata(path);

    final existingIndex = _books.indexWhere((b) => b.id == id);
    if (existingIndex >= 0) {
      final existing = _books[existingIndex];
      existing.filePath = path;
      // Adding the book again moves it first; it was not opened, so it gets no read date.
      existing.addedAt = DateTime.now();
      if ((meta.title?.isNotEmpty ?? false)) existing.title = meta.title!;
      if ((meta.author?.isNotEmpty ?? false)) existing.author = meta.author;
      existing.coverBase64 ??= meta.coverBase64;
      _persist();
      notifyListeners();
      return existing;
    }
    final book = BookEntity(
      id: id,
      title: (meta.title?.isNotEmpty ?? false)
          ? meta.title!
          : _titleFromFilename(filename),
      author: meta.author,
      filePath: path,
      displayFilename: filename,
      addedAt: DateTime.now(),
      coverBase64: meta.coverBase64,
    );
    _books.add(book);
    _persist();
    notifyListeners();
    return book;
  }

  void remove(String id) {
    _books.removeWhere((b) => b.id == id);
    _persist();
    notifyListeners();
  }

  /// Audio of [bookId] became audible: it moves to the front of "Recently
  /// played". Opening a book never calls this.
  void recordPlayback(String bookId, {DateTime? at}) {
    final index = _books.indexWhere((b) => b.id == bookId);
    if (index < 0) return;
    _books[index].lastPlayedAt = at ?? DateTime.now();
    _persist();
    notifyListeners();
  }

  void update(BookEntity book) {
    final i = _books.indexWhere((b) => b.id == book.id);
    if (i < 0) return;
    _books[i] = book;
    _persist();
    notifyListeners();
  }

  /// Sets the cover the user picked, or null to go back to the book's own.
  void setChosenCover(String bookId, String? coverBase64) {
    final book = _books.where((entry) => entry.id == bookId).firstOrNull;
    if (book == null) return;
    book.chosenCoverBase64 = coverBase64;
    _persist();
    notifyListeners();
  }

  /// Resolve a book's file path, marking it as opened. Throws when the
  /// book is unknown or its on-disk file has gone.
  Future<String> openBookFile(String id) async {
    final i = _books.indexWhere((b) => b.id == id);
    if (i < 0) {
      throw const LibraryStoreException(404, 'Book not found in library');
    }
    final book = _books[i];
    if (book.filePath.isEmpty || !await File(book.filePath).exists()) {
      throw LibraryStoreException(
        410,
        'File ${book.displayFilename} is no longer accessible — re-import it.',
      );
    }
    book.lastOpenedAt = DateTime.now();
    _persist();
    notifyListeners();
    return book.filePath;
  }

  /// Returns a parser-safe path for legacy Android imports whose provider
  /// omitted both the filename extension and MIME type. Android file
  /// pickers commonly materialize these files under `cache/file_picker/...`
  /// with a display name such as `Documento de Pietro`; the embedded reader
  /// dispatches by suffix and would otherwise report `Unsupported format:`.
  Future<String> ensureSupportedBookPath(BookEntity book) async {
    final path = book.filePath;
    final lower = path.toLowerCase();
    if (lower.endsWith('.epub') || lower.endsWith('.pdf')) return path;

    final source = File(path);
    if (!await source.exists()) return path;
    final header = await source.openRead(0, 8).fold<List<int>>(
      <int>[],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    final extension = header.length >= 4 &&
            header[0] == 0x25 &&
            header[1] == 0x50 &&
            header[2] == 0x44 &&
            header[3] == 0x46
        ? '.pdf'
        : header.length >= 2 && header[0] == 0x50 && header[1] == 0x4b
        ? '.epub'
        : null;
    if (extension == null) return path;

    final target = File('$path$extension');
    if (!await target.exists()) await source.copy(target.path);
    book.filePath = target.path;
    _persist();
    notifyListeners();
    return target.path;
  }

  // ---- Tags ----------------------------------------------------------

  /// All distinct tags across the library, sorted alphabetically.
  List<String> get allTags =>
      _books.expand((b) => b.tags).toSet().toList()..sort();

  /// Add [tag] to the book with [bookId]. Normalises whitespace and
  /// skips duplicates.
  void addTag(String tag, {required String bookId}) {
    final i = _books.indexWhere((b) => b.id == bookId);
    if (i < 0) return;
    final normalized = tag.trim();
    if (normalized.isEmpty || _books[i].tags.contains(normalized)) return;
    _books[i].tags.add(normalized);
    _persist();
    notifyListeners();
  }

  /// Remove [tag] from the book with [bookId].
  void removeTag(String tag, {required String bookId}) {
    final i = _books.indexWhere((b) => b.id == bookId);
    if (i < 0) return;
    _books[i].tags.remove(tag);
    _persist();
    notifyListeners();
  }

  /// All books that carry [tag].
  List<BookEntity> booksWithTag(String tag) =>
      _books.where((b) => b.tags.contains(tag)).toList();

  // ---- Persistence --------------------------------------------------

  void _load() {
    final raw = _prefs.getString(defaultsKey);
    if (raw == null) return;
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(BookEntity.fromJson)
          .toList();
      _books
        ..clear()
        ..addAll(list);
    } catch (e) {
      _loadError = e.toString();
    }
  }

  /// Keeps covers in files under [directory] instead of in the preference string, so the
  /// index (and every save of it) stays small however large the covers are.
  void useCoverDirectory(Directory directory) {
    _coverDirectory = directory;
    var loaded = false;
    for (final book in _books) {
      if (book.coverBase64 == null) {
        final cover = _readCover('${book.id}.cover');
        if (cover != null) {
          book.coverBase64 = cover;
          loaded = true;
        }
      }
      if (book.chosenCoverBase64 == null) {
        final chosen = _readCover('${book.id}.chosen-cover');
        if (chosen != null) {
          book.chosenCoverBase64 = chosen;
          loaded = true;
        }
      }
    }
    // Covers that were stored inline move to files on this save.
    _persist();
    if (loaded) notifyListeners();
  }

  Directory? _coverDirectory;

  /// The cover text last written to each file, so an unchanged cover is not written again.
  final Map<String, String> _coversOnDisk = {};

  File _coverFile(String name) =>
      File('${_coverDirectory!.path}${Platform.pathSeparator}$name');

  String? _readCover(String name) {
    try {
      final file = _coverFile(name);
      if (!file.existsSync()) return null;
      return _coversOnDisk[name] = file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Writes the covers that changed; returns the file names safely on disk.
  Set<String> _syncCovers() {
    final directory = _coverDirectory;
    if (directory == null) return const {};
    final stored = <String>{};
    try {
      directory.createSync(recursive: true);
    } on FileSystemException {
      return stored;
    }
    final wanted = <String, String>{
      for (final book in _books) ...{
        '${book.id}.cover': ?book.coverBase64,
        '${book.id}.chosen-cover': ?book.chosenCoverBase64,
      },
    };
    for (final MapEntry(key: name, value: cover) in wanted.entries) {
      if (_coversOnDisk[name] != cover) {
        try {
          final target = _coverFile(name);
          final temp = File('${target.path}.tmp')..writeAsStringSync(cover);
          temp.renameSync(target.path);
          _coversOnDisk[name] = cover;
        } on FileSystemException {
          continue;
        }
      }
      stored.add(name);
    }
    for (final name in _coversOnDisk.keys.toList()) {
      if (wanted.containsKey(name)) continue;
      _coversOnDisk.remove(name);
      try {
        final file = _coverFile(name);
        if (file.existsSync()) file.deleteSync();
      } on FileSystemException {
        // A stale cover file is harmless.
      }
    }
    return stored;
  }

  Future<bool> _persist() {
    final onDisk = _syncCovers();
    final encoded = jsonEncode(
      _books.map((b) {
        final json = b.toJson();
        if (onDisk.contains('${b.id}.cover')) json.remove('coverBase64');
        if (onDisk.contains('${b.id}.chosen-cover')) {
          json.remove('chosenCoverBase64');
        }
        return json;
      }).toList(growable: false),
    );
    return _prefs.setString(defaultsKey, encoded);
  }

  // ---- Helpers ------------------------------------------------------

  /// SHA-256 of the file contents, truncated to 32 hex chars (matches
  /// Swift). Streamed so large EPUBs don't blow up memory.
  static Future<String> contentHash(String path) async {
    final sink = AccumulatorSink<Digest>();
    final output = sha256.startChunkedConversion(sink);
    await for (final chunk in File(path).openRead()) {
      output.add(chunk);
    }
    output.close();
    return sink.events.single.toString().substring(0, 32);
  }

  static String _titleFromFilename(String name) {
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return base.replaceAll('_', ' ').replaceAll('-', ' ');
  }
}
