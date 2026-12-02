import 'dart:io';

class LocalAudioEntry {
  const LocalAudioEntry(this.category, this.id, this.bytes);
  final String category, id;
  final int bytes;
}

class ClearAllResult {
  const ClearAllResult(this.removed, this.preserved);
  final int removed, preserved;
}

/// Snapshot of audio storage split between durable downloads and recreatable
/// temporary generated audio, matching iPhone 16e `StorageUsageSnapshot`.
class StorageUsageSnapshot {
  const StorageUsageSnapshot({
    required this.downloadedBytes,
    required this.temporaryBytes,
  });

  final int downloadedBytes;
  final int temporaryBytes;

  int get totalBytes => downloadedBytes + temporaryBytes;

  double fractionOf(int budgetBytes) {
    if (budgetBytes <= 0) return 0.0;
    return (totalBytes / budgetBytes).clamp(0.0, 1.0);
  }
}

/// Only app-owned listening/download directories are eligible for explicit
/// removal. Original books, model installations and arbitrary export paths are
/// outside this module's interface.
class LocalAudioStorage {
  LocalAudioStorage(this.documents, {this.cache});
  final Directory documents;
  final Directory? cache;
  static const categories = ['audiobooks', 'downloads'];

  Future<bool> _isRealDirectory(Directory dir) async =>
      await FileSystemEntity.type(dir.path, followLinks: false) ==
      FileSystemEntityType.directory;

  Future<bool> _isSafeDescendant(Directory parent, Directory target) async {
    if (!await _isRealDirectory(parent) || !await _isRealDirectory(target)) {
      return false;
    }
    final canonicalParent = await parent.resolveSymbolicLinks();
    final canonicalTarget = await target.resolveSymbolicLinks();
    return canonicalTarget.startsWith(
      '$canonicalParent${Platform.pathSeparator}',
    );
  }

  Future<int> _directoryBytes(Directory dir) async {
    if (!await _isRealDirectory(dir)) return 0;
    var bytes = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) bytes += await entity.length();
    }
    return bytes;
  }

  String _segmentName(FileSystemEntity entity) =>
      entity.uri.pathSegments.where((segment) => segment.isNotEmpty).last;

  Future<List<LocalAudioEntry>> scan() async {
    final entries = <LocalAudioEntry>[];
    for (final category in categories) {
      final root = Directory('${documents.path}/$category');
      if (!await _isRealDirectory(root)) continue;
      await for (final child in root.list(followLinks: false)) {
        if (child is! Directory) continue;
        final bytes = await _directoryBytes(child);
        // The 16e lists only books that really hold audio files.
        if (bytes == 0) continue;
        entries.add(LocalAudioEntry(category, _segmentName(child), bytes));
      }
    }
    return entries;
  }

  /// Measures downloaded audiobook audio separately from temporary generated
  /// TTS/streaming audio. Symlink roots are ignored.
  Future<StorageUsageSnapshot> usage({
    Set<String> downloadedIds = const {},
  }) async {
    var downloaded = 0;
    var temporary = 0;

    final downloadsRoot = Directory('${documents.path}/downloads');
    if (await _isRealDirectory(downloadsRoot)) {
      await for (final child in downloadsRoot.list(followLinks: false)) {
        if (child is Directory) downloaded += await _directoryBytes(child);
      }
    }

    final audiobooksRoot = Directory('${documents.path}/audiobooks');
    if (await _isRealDirectory(audiobooksRoot)) {
      await for (final bookDir in audiobooksRoot.list(followLinks: false)) {
        if (bookDir is! Directory) continue;
        final id = _segmentName(bookDir);
        final isDownloadedBook = downloadedIds.contains(id);
        await for (final item in bookDir.list(followLinks: false)) {
          if (item is File) {
            downloaded += await item.length();
          } else if (item is Directory) {
            final name = _segmentName(item);
            final bytes = await _directoryBytes(item);
            if (name.startsWith('listen-') ||
                (name == 'streaming' && !isDownloadedBook)) {
              temporary += bytes;
            } else {
              downloaded += bytes;
            }
          }
        }
      }
    }

    for (final tempRoot in _temporaryCacheRoots()) {
      temporary += await _directoryBytes(tempRoot);
    }

    return StorageUsageSnapshot(
      downloadedBytes: downloaded,
      temporaryBytes: temporary,
    );
  }

  List<Directory> _temporaryCacheRoots() => [
    Directory('${documents.path}/tts-cache'),
    if (cache != null) Directory('${cache!.path}/epub2mp3-tts'),
  ];

  Future<bool> remove(
    LocalAudioEntry entry, {
    required Set<String> activeIds,
  }) async {
    if (!categories.contains(entry.category) ||
        activeIds.contains(entry.id) ||
        entry.id.isEmpty ||
        entry.id == '.' ||
        entry.id == '..' ||
        entry.id.contains(RegExp(r'[/\\\x00]'))) {
      return false;
    }
    final root = Directory('${documents.path}/${entry.category}');
    final target = Directory('${root.path}/${entry.id}');
    if (!await _isSafeDescendant(documents, root) ||
        !await _isSafeDescendant(root, target)) {
      return false;
    }
    await target.delete(recursive: true);
    return true;
  }

  /// Removes only inactive temporary generated audio (`listen-*` sessions,
  /// non-downloaded `streaming/` caches and TTS cache roots). Downloaded
  /// audiobook audio, active audio, original books and models remain intact.
  Future<ClearAllResult> clearTemporaryAudio({
    required Set<String> activeIds,
    Set<String> downloadedIds = const {},
  }) async {
    var removed = 0;
    var preserved = 0;

    final audiobooksRoot = Directory('${documents.path}/audiobooks');
    if (await _isSafeDescendant(documents, audiobooksRoot)) {
      await for (final bookDir in audiobooksRoot.list(followLinks: false)) {
        if (bookDir is! Directory) continue;
        final id = _segmentName(bookDir);
        final isDownloadedBook = downloadedIds.contains(id);
        await for (final item in bookDir.list(followLinks: false)) {
          if (item is! Directory) continue;
          final name = _segmentName(item);
          final isTempDir =
              name.startsWith('listen-') ||
              (name == 'streaming' && !isDownloadedBook);
          if (!isTempDir) continue;
          if (activeIds.contains(id) || activeIds.contains(name)) {
            preserved++;
            continue;
          }
          if (await _isSafeDescendant(bookDir, item)) {
            await item.delete(recursive: true);
            removed++;
          } else {
            preserved++;
          }
        }
      }
    }

    for (final tempRoot in _temporaryCacheRoots()) {
      final parent = tempRoot.parent;
      if (!await _isRealDirectory(tempRoot)) continue;
      if (await _isSafeDescendant(parent, tempRoot)) {
        final bytes = await _directoryBytes(tempRoot);
        await tempRoot.delete(recursive: true);
        if (bytes > 0) removed++;
      } else {
        preserved++;
      }
    }

    return ClearAllResult(removed, preserved);
  }

  /// Removes every downloaded book folder except the active ones, plus any
  /// temporary TTS cache roots; anything that cannot be removed safely is
  /// preserved and counted.
  Future<ClearAllResult> removeAll({required Set<String> activeIds}) async {
    var removed = 0, preserved = 0;
    for (final entry in await scan()) {
      if (await remove(entry, activeIds: activeIds)) {
        removed++;
      } else {
        preserved++;
      }
    }
    for (final tempRoot in _temporaryCacheRoots()) {
      if (!await _isRealDirectory(tempRoot)) continue;
      if (await _isSafeDescendant(tempRoot.parent, tempRoot)) {
        await tempRoot.delete(recursive: true);
      }
    }
    return ClearAllResult(removed, preserved);
  }
}
