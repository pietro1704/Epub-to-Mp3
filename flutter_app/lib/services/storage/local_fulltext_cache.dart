// Mirror of ios/EpubToMp3/EpubToMp3/Features/Offline/Services/LocalFulltextCache.swift
//
// On-disk cache of `EbookFulltext` payloads keyed by bookId. Large EPUB images
// (> 32 KiB) live in content-addressed files under `<book>.resources/<sha256>`
// beside `<book>.json`, so cold reads decode text only and a bounded LRU memory
// cache serves warm opens without touching disk.
//
// All operations swallow errors — the worst case is one extra re-parse
// next launch.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../../models/ebook_fulltext.dart';
import 'local_fulltext_resources.dart';
import 'rebuildable_cache_policy.dart';

class LocalFulltextCache {
  /// Bumped when the payload changes (2: chapter footnotes; 3: one chapter per
  /// EPUB file; 4: externalized large images in `<book>.resources/<sha256>`).
  static const int currentContentVersion = 4;
  static const int _legacyInlineContentVersion = 3;

  LocalFulltextCache({
    Future<Directory> Function()? directoryProvider,
    this.maxBytes = 128 * 1024 * 1024,
    int maxMemoryEntries = kFulltextMemoryEntryLimit,
    int maxMemoryBytes = kFulltextMemoryCostLimitBytes,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectoryProvider,
       _memoryCache = FulltextMemoryCache(
         maxEntries: maxMemoryEntries,
         maxBytes: maxMemoryBytes,
       );

  final Future<Directory> Function() _directoryProvider;
  final int maxBytes;
  final FulltextMemoryCache _memoryCache;
  Directory? _resolvedDirectory;

  static Directory? _activeDirectory;

  static Future<Directory> _defaultDirectoryProvider() async {
    Directory base;
    try {
      base = await getApplicationCacheDirectory();
    } catch (_) {
      base = await getTemporaryDirectory();
    }
    final dir = Directory('${base.path}/fulltext');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Best-effort lookup of the default fulltext cache directory, or `null` when
  /// platform path providers are unavailable (for example in headless tests).
  static Future<Directory?> defaultDirectoryOrNull() async {
    try {
      final dir = await _defaultDirectoryProvider();
      _activeDirectory = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// Resolves a `fulltext-resource://` URI against the most recently active
  /// cache directory, or returns `null` if unknown or invalid.
  static File? resolveActiveResourceFile(String uriOrRelativePath) {
    final dir = _activeDirectory;
    if (dir == null) return null;
    return resolveFulltextResourceFile(dir, uriOrRelativePath);
  }

  Future<Directory> _resolveDirectory() async {
    final dir = await _directoryProvider();
    _resolvedDirectory = dir;
    _activeDirectory = dir;
    return dir;
  }

  Future<File?> _fileFor(String bookId) async {
    final safe = sanitizeFulltextBookId(bookId);
    if (safe == null) return null;
    final dir = await _resolveDirectory();
    return File('${dir.path}/$safe.json');
  }

  /// Resolves [uriOrRelativePath] strictly inside this cache's directory.
  Future<File?> resourceFile(String uriOrRelativePath) async {
    try {
      final dir = await _resolveDirectory();
      return resolveFulltextResourceFile(dir, uriOrRelativePath);
    } catch (_) {
      return null;
    }
  }

  /// Synchronous variant of [resourceFile] once this cache has resolved its directory.
  File? resourceFileSync(String uriOrRelativePath) {
    final dir = _resolvedDirectory;
    if (dir == null) return null;
    return resolveFulltextResourceFile(dir, uriOrRelativePath);
  }

  /// Returns the process-warm payload without touching disk, or `null` on miss.
  EbookFulltext? inMemoryPayload(String bookId) {
    final safe = sanitizeFulltextBookId(bookId);
    return safe == null ? null : _memoryCache.get(safe);
  }

  /// Drops only the in-memory copy of [bookId]; durable files stay untouched.
  void evictInMemory(String bookId) {
    final safe = sanitizeFulltextBookId(bookId);
    if (safe != null) _memoryCache.remove(safe);
  }

  /// Approximate byte cost retained in the bounded in-memory cache.
  int get memoryCacheBytes => _memoryCache.totalBytes;

  /// Number of books currently retained in the bounded in-memory cache.
  int get memoryCacheLength => _memoryCache.length;

  /// Returns the cached payload if present + decodable; null otherwise.
  ///
  /// Warm opens hit the bounded in-memory cache without touching disk. Cold
  /// reads decode off the UI isolate, verify referenced image files exist, and
  /// lazily migrate legacy v3 inline-image payloads to v4 files once.
  Future<EbookFulltext?> read(String bookId) async {
    try {
      final safe = sanitizeFulltextBookId(bookId);
      if (safe == null) return null;
      final warm = _memoryCache.get(safe);
      if (warm != null) return warm;

      final dir = await _resolveDirectory();
      final file = File('${dir.path}/$safe.json');
      if (!await file.exists()) return null;

      final dirPath = dir.path;
      final filePath = file.path;
      final outcome = await Isolate.run(
        () => _readAndMigrateSync(filePath, dirPath, safe),
      );
      if (outcome == null) return null;

      _memoryCache.put(safe, outcome.payload);
      // Access tracking is best effort and must not delay the book.
      unawaited(_touch(file));
      if (outcome.migrated) {
        unawaited(_reclaimRebuildableBytes(dir, preservingBookId: safe));
      }
      return outcome.payload;
    } catch (_) {
      return null;
    }
  }

  static ({EbookFulltext payload, bool migrated})? _readAndMigrateSync(
    String filePath,
    String dirPath,
    String safeBookId,
  ) {
    final file = File(filePath);
    final dir = Directory(dirPath);
    final txt = file.readAsStringSync();
    final decoded = jsonDecode(txt);
    if (decoded is! Map<String, dynamic>) return null;
    final version = decoded['readerContentVersion'];
    if (version != currentContentVersion &&
        version != _legacyInlineContentVersion) {
      return null;
    }
    var payload = EbookFulltext.fromJson(decoded);
    var migrated = false;
    if (version == _legacyInlineContentVersion &&
        hasInlineLargeResources(payload)) {
      payload = externalizeFulltextResourcesSync(payload, dir, safeBookId);
      _writeJsonAtomicSync(file, dir, safeBookId, payload);
      migrated = true;
    }
    if (!allReferencedResourcesExistSync(dir, payload)) return null;
    return (payload: payload, migrated: migrated);
  }

  /// Best-effort save. Moves large inline images into content-addressed files
  /// before atomically committing the JSON payload, then retains the lightweight
  /// externalized payload in memory.
  Future<void> save(EbookFulltext payload, String bookId) async {
    try {
      final safe = sanitizeFulltextBookId(bookId);
      if (safe == null) return;
      final dir = await _resolveDirectory();
      final file = File('${dir.path}/$safe.json');
      final dirPath = dir.path;
      final filePath = file.path;
      final stored = await Isolate.run(
        () => _saveExternalizedSync(payload, filePath, dirPath, safe),
      );
      _memoryCache.put(safe, stored);
      await _touch(file);
      await _reclaimRebuildableBytes(dir, preservingBookId: safe);
    } catch (_) {
      // intentionally ignored
    }
  }

  static EbookFulltext _saveExternalizedSync(
    EbookFulltext payload,
    String filePath,
    String dirPath,
    String safeBookId,
  ) {
    final dir = Directory(dirPath);
    final file = File(filePath);
    final externalized = externalizeFulltextResourcesSync(
      payload,
      dir,
      safeBookId,
    );
    _writeJsonAtomicSync(file, dir, safeBookId, externalized);
    return externalized;
  }

  static void _writeJsonAtomicSync(
    File file,
    Directory dir,
    String safeBookId,
    EbookFulltext payload,
  ) {
    final tmp = File(
      '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    tmp.writeAsStringSync(
      jsonEncode({
        ...payload.toJson(),
        'readerContentVersion': currentContentVersion,
      }),
      flush: true,
    );
    tmp.renameSync(file.path);
    pruneUnreferencedResourcesSync(
      dir,
      safeBookId,
      referencedResourcePaths(payload),
    );
  }

  Future<void> evict(String bookId) async {
    try {
      final safe = sanitizeFulltextBookId(bookId);
      if (safe == null) return;
      _memoryCache.remove(safe);
      final f = await _fileFor(bookId);
      if (f == null) return;
      if (await f.exists()) await f.delete();
      final access = File('${f.path}.last_access');
      if (await access.exists()) await access.delete();
      final resources = Directory(
        '${f.parent.path}/$safe.$kFulltextResourceDirExtension',
      );
      if (await resources.exists()) await resources.delete(recursive: true);
    } catch (_) {
      // intentionally ignored
    }
  }

  Future<void> _touch(File file) async {
    try {
      await File('${file.path}.last_access').writeAsString(
        DateTime.now().toUtc().toIso8601String(),
        flush: true,
      );
    } catch (error) {
      // Access tracking is best effort.
      debugPrint('LocalFulltextCache: could not record access: $error');
    }
  }

  Future<void> _reclaimRebuildableBytes(
    Directory directory, {
    String? preservingBookId,
  }) async {
    try {
      final entries = <RebuildableCacheEntry>[];
      await for (final entity in directory.list()) {
        if (entity is! File ||
            !entity.path.endsWith('.json') ||
            entity.path.endsWith('.tmp')) {
          continue;
        }
        final fileName = entity.uri.pathSegments.last;
        final safe = fileName.substring(0, fileName.length - '.json'.length);
        final stat = await entity.stat();
        final resourceBytes = resourceDirectoryBytesSync(
          Directory('${directory.path}/$safe.$kFulltextResourceDirExtension'),
        );
        final marker = File('${entity.path}.last_access');
        final accessed = await marker.exists()
            ? DateTime.tryParse(await marker.readAsString())
            : stat.modified;
        entries.add(
          RebuildableCacheEntry(
            key: entity.path,
            bytes: stat.size + resourceBytes,
            lastAccessedAt: (accessed ?? stat.modified).toUtc(),
          ),
        );
      }
      final preservedPath = preservingBookId == null
          ? null
          : '${directory.path}/$preservingBookId.json';
      final plan = RebuildableCachePolicy(maxBytes: maxBytes).evictionPlan(
        entries,
      );
      for (final path in plan) {
        if (path == preservedPath) continue;
        final file = File(path);
        final fileName = file.uri.pathSegments.last;
        final safe = fileName.substring(0, fileName.length - '.json'.length);
        if (await file.exists()) await file.delete();
        final marker = File('$path.last_access');
        if (await marker.exists()) await marker.delete();
        final resources = Directory(
          '${directory.path}/$safe.$kFulltextResourceDirExtension',
        );
        if (await resources.exists()) await resources.delete(recursive: true);
        _memoryCache.remove(safe);
      }
    } catch (error) {
      // Rebuildable text; a later maintenance pass can retry.
      debugPrint('LocalFulltextCache: eviction stopped: $error');
    }
  }
}
