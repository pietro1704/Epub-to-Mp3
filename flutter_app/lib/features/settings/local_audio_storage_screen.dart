import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/library_screen.dart' show libraryStoreProvider;
import '../../services/conversion/local_conversion_job.dart';
import '../../services/storage/offline_cache_eviction.dart'
    show kDefaultOfflineCacheBudgetBytes;
import '../../state/providers.dart';
import 'local_audio_storage.dart';

class _StorageScreenSnapshot {
  const _StorageScreenSnapshot(this.usage, this.entries);
  final StorageUsageSnapshot usage;
  final List<LocalAudioEntry> entries;
}

class LocalAudioStorageScreen extends ConsumerStatefulWidget {
  const LocalAudioStorageScreen({
    super.key,
    this.storageOverride,
    this.embedded = false,
  });

  final LocalAudioStorage? storageOverride;

  /// The storage rows of the Settings screen, as on the iPhone (usage, manage, refresh and the two
  /// clear actions). Otherwise the screen lists the downloaded books to remove one by one.
  final bool embedded;

  @override
  ConsumerState<LocalAudioStorageScreen> createState() =>
      _LocalAudioStorageState();
}

class _LocalAudioStorageState extends ConsumerState<LocalAudioStorageScreen> {
  late final Future<LocalAudioStorage> _storage;
  late Future<_StorageScreenSnapshot> _snapshot;

  @override
  void initState() {
    super.initState();
    _storage = widget.storageOverride != null
        ? Future.value(widget.storageOverride!)
        : _resolveStorage();
    _snapshot = _loadSnapshot();
  }

  Future<LocalAudioStorage> _resolveStorage() async {
    final docs = await getApplicationDocumentsDirectory();
    Directory? cache;
    try {
      cache = await getApplicationCacheDirectory();
    } catch (_) {
      cache = null;
    }
    return LocalAudioStorage(docs, cache: cache);
  }

  Set<String> _downloadedIds() => {
    for (final book in ref.read(libraryStoreProvider).books)
      if (book.cachedOffline) ...[
        book.id,
        if (book.lastJobId != null) book.lastJobId!,
      ],
  };

  Future<_StorageScreenSnapshot> _loadSnapshot() async {
    final storage = await _storage;
    final downloaded = _downloadedIds();
    final usage = await storage.usage(downloadedIds: downloaded);
    final entries = await storage.scan();
    return _StorageScreenSnapshot(usage, entries);
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => _snapshot = _loadSnapshot());
  }

  String _formatBytes(int bytes) {
    final safe = bytes < 0 ? 0 : bytes;
    if (safe >= 1024 * 1024 * 1024) {
      return '${(safe / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (safe >= 1024 * 1024) {
      return '${(safe / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (safe >= 1024) {
      return '${(safe / 1024).toStringAsFixed(1)} KB';
    }
    return '$safe B';
  }

  String _titleOf(LocalAudioEntry entry) =>
      ref
          .read(libraryStoreProvider)
          .books
          .where((book) => book.id == entry.id || book.lastJobId == entry.id)
          .firstOrNull
          ?.resolvedTitle ??
      entry.id;

  Future<Set<String>> _activeIds() async {
    final history = await ref
        .read(localConversionJobStoreProvider)
        .loadHistory();
    final player = ref.read(globalAudioPlayerProvider);
    return {
      if (player.currentBookId != null) player.currentBookId!,
      for (final book
          in ref
              .read(libraryStoreProvider)
              .books
              .where((book) => book.id == player.currentBookId))
        if (book.lastJobId != null) book.lastJobId!,
      for (final job in history.jobs.where(
        (job) => ![
          LocalConversionJobStatus.completed,
          LocalConversionJobStatus.failed,
          LocalConversionJobStatus.cancelled,
        ].contains(job.status),
      )) ...[job.bookId, job.jobId],
    };
  }

  Future<void> _showRemovalFailure(Object error) async {
    if (!mounted) return;
    final t = AppLocalizations.of(context)!;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.storageRemovalFailedTitle),
        content: Text('${t.storageRemovalFailedMessage}\n\n$error'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.done),
          ),
        ],
      ),
    );
  }

  Future<void> _clearTemporary() async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.clearTemporaryAudioConfirmTitle),
        content: Text(t.clearTemporaryAudioConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final active = await _activeIds();
      final storage = await _storage;
      final result = await storage.clearTemporaryAudio(
        activeIds: active,
        downloadedIds: _downloadedIds(),
      );
      if (!mounted) return;
      _refresh();
      if (result.preserved > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t.storageUnrecognizedAudioMessage(result.preserved)),
          ),
        );
      }
    } catch (error) {
      await _showRemovalFailure(error);
      _refresh();
    }
  }

  Future<void> _clearAll() async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.clearAllDownloadsConfirmTitle),
        content: Text(t.clearAllDownloadsConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final active = await _activeIds();
      final storage = await _storage;
      final result = await storage.removeAll(activeIds: active);
      final library = ref.read(libraryStoreProvider);
      final remaining = (await storage.scan()).map((e) => e.id).toSet();
      for (final book in library.books.where((b) => b.cachedOffline)) {
        if (!remaining.contains(book.id) &&
            !remaining.contains(book.lastJobId)) {
          book.cachedOffline = false;
          library.update(book);
        }
      }
      if (!mounted) return;
      _refresh();
      if (result.preserved > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t.storageUnrecognizedAudioMessage(result.preserved)),
          ),
        );
      }
    } catch (error) {
      await _showRemovalFailure(error);
      _refresh();
    }
  }

  Future<void> _remove(LocalAudioEntry entry) async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.removeAudioTitle),
        content: Text(t.removeBookDownloadConfirmMessage(_titleOf(entry))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final active = await _activeIds();
      final storage = await _storage;
      if (await storage.remove(entry, activeIds: active)) {
        final library = ref.read(libraryStoreProvider);
        for (final book in library.books.where(
          (book) => book.id == entry.id || book.lastJobId == entry.id,
        )) {
          book.cachedOffline = false;
          library.update(book);
        }
      }
      _refresh();
    } catch (error) {
      await _showRemovalFailure(error);
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final books = ref.watch(libraryStoreProvider).books;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (widget.embedded) return _overview(context, t, cs, tt);
    return Scaffold(
      appBar: AppBar(
        title: Text(t.storageSection),
        actions: [
          IconButton(
            tooltip: t.storageRefresh,
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: FutureBuilder<_StorageScreenSnapshot>(
        future: _snapshot,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(t.errorWithMessage('${snapshot.error}')));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snapshot.data!.entries;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Text(t.noDownloadedBooks),
                ),
              for (final entry in entries)
                Card(
                  child: ListTile(
                    title: Text(
                      books
                              .where(
                                (book) =>
                                    book.id == entry.id ||
                                    book.lastJobId == entry.id,
                              )
                              .firstOrNull
                              ?.resolvedTitle ??
                          entry.id,
                    ),
                    subtitle: Text(_formatBytes(entry.bytes)),
                    trailing: IconButton(
                      tooltip: t.remove,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _remove(entry),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _overview(
    BuildContext context,
    AppLocalizations t,
    ColorScheme cs,
    TextTheme tt,
  ) {
    return FutureBuilder<_StorageScreenSnapshot>(
      future: _snapshot,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const SizedBox.shrink();
        }
        if (!snapshot.hasData) return const SizedBox(height: 120);
        final usage = snapshot.data!.usage;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: Icon(
                      Icons.storage_outlined,
                      color: cs.onSurfaceVariant,
                    ),
                    title: Text(t.storageUsage),
                    trailing: Text(_formatBytes(usage.totalBytes)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Semantics(
                      label: t.storageUsage,
                      child: LinearProgressIndicator(
                        key: const ValueKey('storage-usage-bar'),
                        value: usage.fractionOf(
                          kDefaultOfflineCacheBudgetBytes,
                        ),
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: Text(t.storageOfflineAudio),
                    trailing: Text(_formatBytes(usage.downloadedBytes)),
                  ),
                  ListTile(
                    title: Text(t.storageTemporaryAudio),
                    trailing: Text(_formatBytes(usage.temporaryBytes)),
                  ),
                  ListTile(
                    title: Text(t.storageTotal),
                    trailing: Text(_formatBytes(usage.totalBytes)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
              child: Text(
                t.storageFooter,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.refresh, color: cs.onSurfaceVariant),
                    title: Text(t.storageRefresh),
                    onTap: _refresh,
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: Icon(Icons.delete_sweep_outlined, color: cs.error),
                    title: Text(
                      t.clearTemporaryAudio,
                      style: TextStyle(color: cs.error),
                    ),
                    onTap: _clearTemporary,
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: Icon(Icons.delete_outline, color: cs.error),
                    title: Text(
                      t.clearAllDownloads,
                      style: TextStyle(color: cs.error),
                    ),
                    onTap: _clearAll,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
