import '../conversion/filename_cover.dart';
import 'cover_chooser_dialog.dart';
import 'cover_decoder.dart';
import 'cover_image.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:path_provider/path_provider.dart';

import 'public_book_catalog.dart';
import 'public_book_discovery_sheet.dart';
import 'public_book_download.dart';
import 'whole_book_download.dart';
import 'public_book_import.dart';
import '../../design_system/menu_animation.dart';
import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart' show ReadingPositionSettings;
import '../../models/book_entity.dart';
import '../conversion/epub_metadata_reader.dart';
import '../conversion/library_shelf_reader.dart';
import '../conversion/pdf_first_page_cover.dart';
import '../conversion/local_conversion_record.dart';
import 'linux_book_import.dart';
import 'storage/library_store.dart';
import 'storage/local_conversion_store.dart';
import '../../state/providers.dart';
import '../playback/playback_recency_recorder.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'library_columns.dart';
import '../../screens/book_language_sheet.dart';
import 'library_book_facts.dart';
import 'library_language_name.dart';
import 'library_recency.dart';
import 'library_measurements.dart';
import '../../models/latin_sort_key.dart';
import '../reader/pdf_reader_screen.dart' show PdfPageStore, isPdfFilePath;

part 'library_book_tile.dart';
part 'library_filter_controls.dart';

/// The conversion history the library cards share: one load for every tile instead of one per
/// tile. Cards read it without watching, so a job update does not recompute every card; it is
/// loaded again on the next read after a job changes or the Library is entered again.
final libraryConversionHistoryProvider = FutureProvider<LocalConversionHistory>(
  (ref) {
    final changes = LocalConversionJobStore.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(changes.cancel);
    ref.listen(appDestinationProvider, (_, destination) {
      if (destination == AppDestination.library) ref.invalidateSelf();
    });
    return ref.watch(localConversionJobStoreProvider).loadHistory();
  },
);

/// Card facts for one book, read from data the app already keeps (never converts or parses).
final libraryBookFactsProvider =
    FutureProvider.family<LibraryBookFacts, BookEntity>((ref, book) async {
      final isPdf = isPdfFilePath(book.filePath);
      final settings = ref.read(settingsProvider);
      final pdfPages = PdfPageStore(ref.watch(sharedPrefsProvider));
      final resumeStore = ref.watch(resumeStoreProvider);
      final readingPosition = isPdf
          ? null
          : settings.savedReadingPosition(book.id);
      final pdfPage = isPdf ? pdfPages.savedPage(book.id) : null;
      final resume = isPdf ? null : resumeStore.loadBookPosition(book.id);
      ref.listen(appDestinationProvider, (_, destination) {
        if (destination != AppDestination.library) return;
        final changed = isPdf
            ? pdfPages.savedPage(book.id) != pdfPage
            : settings.savedReadingPosition(book.id) != readingPosition ||
                  (readingPosition == null &&
                      resumeStore.loadBookPosition(book.id)?.chapter !=
                          resume?.chapter);
        if (changed) ref.invalidateSelf();
      });
      final fulltext = await ref
          .watch(localFulltextCacheProvider)
          .read(book.id);
      final history = await ref.read(libraryConversionHistoryProvider.future);
      final job = history.jobs.where((j) => j.bookId == book.id).firstOrNull;
      final corrected = ref
          .watch(bookLanguageCorrectionsProvider)
          .decision(book.id)
          .bookLanguage;
      final language = ref
          .watch(bookLanguageCacheProvider)
          .knownPrimaryLanguage(book.id, corrected: corrected);
      final measurements = ref.watch(libraryMeasurementsProvider);
      final pageCount = isPdf
          ? await measurements.pageCount(book.filePath)
          : null;
      final finished = [
        for (final chapter in job?.chapters ?? const <LocalConversionChapter>[])
          if (chapter.status == 'completed') chapter.outputPath,
      ];
      final audioSeconds = finished.contains(null)
          ? null
          : await measurements.audioSeconds(finished.cast<String>());
      return LibraryBookFacts.of(
        book,
        fulltext: fulltext,
        job: job,
        readingPosition: readingPosition,
        resume: resume,
        pageCount: pageCount,
        pdfPage: pdfPage,
        languageCode: language,
        audioSeconds: audioSeconds,
        lastReadAt: LibraryRecency.of([book]).lastReadAt(book.id),
      );
    });

final libraryStoreProvider = ChangeNotifierProvider<LibraryStore>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  final store = LibraryStore(
    prefs: prefs,
    metadataReader: readEpubMetadata,
    shelfReader: readLibraryShelf,
    pdfCoverReader: renderPdfFirstPageCover,
  );
  unawaited(
    getApplicationSupportDirectory().then(
      (support) =>
          store.useCoverDirectory(Directory('${support.path}/library-covers')),
      // Without a platform directory the covers simply stay in preferences.
      onError: (Object _) {},
    ),
  );
  unawaited(store.refreshShelf());
  return store;
});

enum _SortMode { lastPlayed, lastOpened, title, dateAdded }

const _sortModePreferenceKey = 'library.sortMode.v1';

_SortMode _savedSortMode(SharedPreferences prefs) {
  final stored = prefs.getString(_sortModePreferenceKey);
  return _SortMode.values.firstWhere(
    (mode) => mode.name == stored,
    orElse: () => _SortMode.lastPlayed,
  );
}

/// Records playback recency for the book whose audio is audible.
final playbackRecencyProvider = Provider<PlaybackRecencyRecorder>((ref) {
  final recorder = PlaybackRecencyRecorder(
    player: ref.watch(globalAudioPlayerProvider),
    bookId: () => ref.read(currentlyPlayingBookIdProvider),
    onPlayed: (bookId) => ref.read(libraryStoreProvider).recordPlayback(bookId),
  );
  ref.onDispose(recorder.dispose);
  return recorder;
});

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  late _SortMode _sortMode = _savedSortMode(ref.read(sharedPrefsProvider));
  late int? _requestedColumns = readRequestedColumns(
    ref.read(sharedPrefsProvider).get(libraryColumnsPreferenceKey),
  );
  String? _selectedTag;
  String _searchQuery = '';

  LinuxBookImport? _linuxImport;

  @override
  void initState() {
    super.initState();
    if (!LinuxBookImport.isAvailable) return;
    final receiver = _linuxImport = LinuxBookImport(
      (paths, {required openInReader}) =>
          _importBooks(paths, openInReader: openInReader, revealLibrary: true),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) receiver.start();
    });
  }

  @override
  void dispose() {
    _linuxImport?.dispose();
    super.dispose();
  }

  Future<void> _showAddBook() async {
    final book = await showModalBottomSheet<BookEntity>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      isDismissible: false,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheetContext) => PublicBookDiscoverySheet(
        onPickFile: () {
          Navigator.pop(sheetContext);
          if (mounted) _pickAndImport();
        },
        onDownload: _downloadPublicBook,
        onCancelDownload: () => _publicBookCancellation?.cancel(),
      ),
    );
    if (mounted && book != null) _openInReader(ref, book);
  }

  PublicBookCancellation? _publicBookCancellation;

  Future<BookEntity> _downloadPublicBook(PublicBook book) async {
    final store = ref.read(libraryStoreProvider);
    final support = await getApplicationSupportDirectory();
    final cancellation = _publicBookCancellation = PublicBookCancellation();
    final download = await PublicBookDownload().download(
      uri: book.downloadUri,
      format: book.format,
      directory: Directory.fromUri(support.uri.resolve('library-books/')),
      cancellation: cancellation,
    );
    return importDownloadedPublicBook(
      store: store,
      download: download,
      displayFilename: '${book.title}.${book.format.name}',
      cancellation: cancellation,
    );
  }

  Future<void> _pickAndImport() async {
    final t = AppLocalizations.of(context)!;
    try {
      final paths = LinuxBookImport.isAvailable
          ? await LinuxBookImport.choose(
              title: t.addBook,
              cancel: t.cancel,
              accept: t.addBook,
            )
          : (await FilePicker.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['epub', 'pdf'],
            )).map((file) => file.path).nonNulls;
      await _importBooks(paths);
    } on Exception catch (error) {
      _showImportError(error.toString());
    }
  }

  Future<void> _pasteBooks() async {
    try {
      await _importBooks(await LinuxBookImport.paste());
    } on Exception catch (error) {
      _showImportError(error.toString());
    }
  }

  Future<void> _importBooks(
    Iterable<String> paths, {
    bool openInReader = false,
    bool revealLibrary = false,
  }) async {
    BookEntity? firstBook;
    for (final path in paths.toSet()) {
      if (!mounted) return;
      if (LinuxBookImport.isAvailable &&
          !const ['.epub', '.pdf'].any(path.toLowerCase().endsWith)) {
        continue;
      }
      try {
        final book = await ref.read(libraryStoreProvider).importBook(path);
        firstBook ??= book;
      } on LibraryStoreException catch (error) {
        _showImportError(error.message);
      }
    }
    if (!mounted || firstBook == null) return;
    if (openInReader) {
      _openInReader(ref, firstBook);
    } else if (revealLibrary) {
      ref.read(appDestinationProvider.notifier).state = AppDestination.library;
    }
  }

  void _showImportError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _openInReader(WidgetRef ref, BookEntity book) {
    ref.read(currentlyReadingBookIdProvider.notifier).set(book.id);
    ref.read(appDestinationProvider.notifier).state = AppDestination.reader;
  }

  void _showBookActions(
    BuildContext context,
    LibraryStore store,
    BookEntity book,
  ) {
    final t = AppLocalizations.of(context)!;
    final excludedFromBackup = _backupExclusion(store, book);
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: Text(t.libraryDownloadWholeBook),
              onTap: () async {
                Navigator.of(context).pop();
                final history = await ref.read(
                  libraryConversionHistoryProvider.future,
                );
                if (wholeBookChapters(book.id, history) != null) {
                  ref.read(wholeBookDownloadRequestProvider.notifier).state =
                      book.id;
                  _openInReader(ref, book);
                  return;
                }
                ref.read(manualDownloadRequestProvider.notifier).state =
                    book.filePath;
                ref.read(appDestinationProvider.notifier).state =
                    AppDestination.conversion;
              },
            ),
            ListTile(
              leading: const Icon(Icons.translate),
              title: Text(t.bookLanguageMenu),
              onTap: () async {
                Navigator.pop(context);
                final corrections = ref.read(bookLanguageCorrectionsProvider);
                final choice = await showBookLanguageSheet(
                  this.context,
                  ref,
                  book,
                );
                if (choice != null) {
                  await corrections.set(choice, bookId: book.id);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: Text(t.libraryChangeCover),
              onTap: () {
                Navigator.pop(context);
                _changeCover(store, book);
              },
            ),
            if (excludedFromBackup != null)
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: Text(
                  excludedFromBackup
                      ? t.libraryIncludeInBackup
                      : t.libraryExcludeFromBackup,
                ),
                onTap: () async {
                  Navigator.pop(context);
                  try {
                    await store.setBookExcludedFromBackup(
                      book.id,
                      !excludedFromBackup,
                    );
                  } on Object {
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text(t.libraryBackupChangeFailed)),
                    );
                  }
                },
              ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                t.removeFromLibrary,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () {
                Navigator.pop(context);
                _confirmRemove(context, store, book);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeCover(LibraryStore store, BookEntity book) async {
    if (!await showCoverChooser(context, store, book) || !mounted) return;
    // A player already holding this book shows the new cover too.
    final player = ref.read(globalAudioPlayerProvider);
    if (player.currentBookId != book.id) return;
    final cover = book.displayCoverBase64;
    player.coverArtData = cover == null ? null : base64Decode(cover);
  }

  bool? _backupExclusion(LibraryStore store, BookEntity book) {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.linux &&
        defaultTargetPlatform != TargetPlatform.windows) {
      return null;
    }
    try {
      return store.isBookExcludedFromBackup(book);
    } on StateError {
      return null;
    }
  }

  void _confirmRemove(
    BuildContext context,
    LibraryStore store,
    BookEntity book,
  ) {
    final t = AppLocalizations.of(context)!;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: Text(t.removeBookTitle),
        content: Text(t.removeBookMessage(book.resolvedTitle)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.cancel),
          ),
          FilledButton(
            onPressed: () {
              store.remove(book.id);
              ref.read(bookmarkStoreProvider).removeAll(book.id);
              if (ref.read(currentlyReadingBookIdProvider) == book.id) {
                ref.read(currentlyReadingBookIdProvider.notifier).set(null);
              }
              unawaited(
                ref
                    .read(bookDerivedDataRemoverProvider)
                    .remove(
                      book.id,
                      player: ref.read(globalAudioPlayerProvider),
                    ),
              );
              Navigator.pop(context);
            },
            child: Text(t.remove),
          ),
        ],
      ),
    );
  }

  List<BookEntity> _filtered(List<BookEntity> books, Locale locale) {
    var base = _selectedTag != null
        ? books.where((b) => b.tags.contains(_selectedTag)).toList()
        : List<BookEntity>.from(books);
    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      base = base.where((b) {
        return b.resolvedTitle.toLowerCase().contains(q) ||
            (b.author?.toLowerCase().contains(q) ?? false) ||
            b.tags.any((t) => t.toLowerCase().contains(q));
      }).toList();
    }
    switch (_sortMode) {
      case _SortMode.lastPlayed:
        base = LibraryRecency.of(base).order(base);
      case _SortMode.lastOpened:
        base.sort(
          (a, b) => (b.lastOpenedAt ?? b.addedAt).compareTo(
            a.lastOpenedAt ?? a.addedAt,
          ),
        );
      case _SortMode.title:
        final spanish = locale.languageCode == 'es';
        final keys = {
          for (final book in base)
            book.id: latinSortKey(book.resolvedTitle, spanish: spanish),
        };
        base.sort((a, b) {
          final folded = keys[a.id]!.compareTo(keys[b.id]!);
          return folded != 0
              ? folded
              : a.resolvedTitle.toLowerCase().compareTo(
                  b.resolvedTitle.toLowerCase(),
                );
        });
      case _SortMode.dateAdded:
        base.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    }
    return base;
  }

  @override
  Widget build(BuildContext context, [WidgetRef? _]) {
    final t = AppLocalizations.of(context)!;
    final store = ref.watch(libraryStoreProvider);
    final books = _filtered(store.books, Localizations.localeOf(context));
    final allTags = store.allTags;

    final library = Scaffold(
      appBar: AppBar(
        title: Text(t.libraryTitle),
        actions: [
          Semantics(
            label: t.sortLibrary,
            child: PopupMenuButton<_SortMode>(
              popUpAnimationStyle: kMenuAnimationStyle,
              icon: const Icon(Icons.sort),
              tooltip: t.sortLibrary,
              onSelected: (mode) {
                ref
                    .read(sharedPrefsProvider)
                    .setString(_sortModePreferenceKey, mode.name);
                setState(() => _sortMode = mode);
              },
              itemBuilder: (_) => [
                _sortItem(t.sortLastPlayed, _SortMode.lastPlayed),
                _sortItem(t.sortLastOpened, _SortMode.lastOpened),
                _sortItem(t.sortTitle, _SortMode.title),
                _sortItem(t.sortDateAdded, _SortMode.dateAdded),
              ],
            ),
          ),
          Semantics(
            label: t.libraryColumns,
            child: PopupMenuButton<int>(
              popUpAnimationStyle: kMenuAnimationStyle,
              icon: const Icon(Icons.view_column_outlined),
              tooltip: t.libraryColumns,
              onSelected: (count) {
                ref
                    .read(sharedPrefsProvider)
                    .setInt(libraryColumnsPreferenceKey, count);
                setState(() => _requestedColumns = count);
              },
              itemBuilder: (_) => [
                for (final count in libraryColumnChoices) _columnItem(count),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: t.addBook,
            onPressed: _showAddBook,
          ),
        ],
      ),
      body: store.books.isEmpty
          ? _EmptyLibrary(onAdd: _showAddBook)
          : Column(
              children: [
                LibraryFilterControls(
                  searchQuery: _searchQuery,
                  selectedTag: _selectedTag,
                  allTags: allTags,
                  onSearchChanged: (value) =>
                      setState(() => _searchQuery = value),
                  onTagChanged: (value) => setState(() => _selectedTag = value),
                ),
                // Book grid
                Expanded(
                  child: books.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(t.noResults),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _showAddBook,
                                icon: const Icon(Icons.add),
                                label: Text(t.addBook),
                              ),
                            ],
                          ),
                        )
                      : _BookGrid(
                          requestedColumns: _requestedColumns,
                          books: books,
                          onTap: (book) => _openInReader(ref, book),
                          onLongPress: (book) =>
                              _showBookActions(context, store, book),
                        ),
                ),
              ],
            ),
    );
    if (!LinuxBookImport.isAvailable) return library;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () {
          if (ref.read(appDestinationProvider) == AppDestination.library) {
            _pasteBooks();
          }
        },
      },
      child: Focus(autofocus: true, child: library),
    );
  }

  PopupMenuItem<int> _columnItem(int count) {
    return PopupMenuItem(
      value: count,
      child: Row(
        children: [
          if (_requestedColumns == count)
            Icon(
              Icons.check,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            )
          else
            const SizedBox(width: 18),
          const SizedBox(width: 8),
          Text('$count'),
        ],
      ),
    );
  }

  PopupMenuItem<_SortMode> _sortItem(String label, _SortMode mode) {
    return PopupMenuItem(
      value: mode,
      child: Row(
        children: [
          if (_sortMode == mode)
            Icon(
              Icons.check,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            )
          else
            const SizedBox(width: 18),
          const SizedBox(width: 8),
          Flexible(child: Text(label)),
        ],
      ),
    );
  }
}
