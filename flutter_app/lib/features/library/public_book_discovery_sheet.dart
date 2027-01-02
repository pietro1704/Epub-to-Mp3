import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../../models/book_entity.dart';
import 'public_book_catalog.dart';
import 'public_book_search.dart';

class PublicBookDiscoverySheet extends StatefulWidget {
  const PublicBookDiscoverySheet({
    super.key,
    required this.onPickFile,
    required this.onDownload,
    this.onCancelDownload,
    this.search,
  });

  final VoidCallback onPickFile;
  final Future<BookEntity> Function(PublicBook) onDownload;

  /// Abandons the download started by [onDownload]; it must not import the book.
  final VoidCallback? onCancelDownload;

  /// The live catalog search; tests inject a fake.
  final Future<PublicBookPage> Function(
    String query,
    PublicBookLanguage language,
    int page,
  )?
  search;

  @override
  State<PublicBookDiscoverySheet> createState() =>
      _PublicBookDiscoverySheetState();
}

class _PublicBookDiscoverySheetState extends State<PublicBookDiscoverySheet> {
  String _query = '';
  PublicBookLanguage _language = PublicBookLanguage.all;
  late final _search = widget.search ?? PublicBookSearch().search;
  Timer? _debounce;
  List<PublicBook> _live = const [];
  bool _hasMore = false;
  bool _searching = false;
  bool _gutenbergUnavailable = false;
  bool _searchTimedOut = false;
  bool _searchFailed = false;
  int _searchRun = 0;
  int _page = 1;
  PublicBook? _downloading;
  BookEntity? _imported;
  String? _errorMessage;

  int _attempt = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _queryChanged(String query) {
    _debounce?.cancel();
    setState(() {
      _query = query;
      _errorMessage = null;
    });
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _runSearch(reset: true),
    );
  }

  void _languageChanged(PublicBookLanguage language) {
    setState(() => _language = language);
    _debounce?.cancel();
    _runSearch(reset: true);
  }

  Future<void> _runSearch({required bool reset}) async {
    final run = ++_searchRun;
    final query = _query.trim();
    if (query.isEmpty) {
      setState(() {
        _live = const [];
        _hasMore = false;
        _searching = false;
        _searchFailed = false;
        _gutenbergUnavailable = false;
        _page = 1;
      });
      return;
    }
    final page = reset ? 1 : _page + 1;
    setState(() {
      _searching = true;
      _searchFailed = false;
      _searchTimedOut = false;
      if (reset) {
        _live = const [];
        _hasMore = false;
        _gutenbergUnavailable = false;
      }
    });
    try {
      final result = await _search(query, _language, page);
      if (!mounted || run != _searchRun) return;
      setState(() {
        _live = reset ? result.books : [..._live, ...result.books];
        _hasMore = result.hasMore;
        _page = page;
        _gutenbergUnavailable = result.gutenbergUnavailable;
      });
    } on Object catch (e) {
      // Any failure ends the search with a message, never a silent empty list.
      if (mounted && run == _searchRun) {
        setState(() {
          _searchFailed = true;
          _searchTimedOut = e is PublicBookSearchTimeout;
        });
      }
    } finally {
      if (mounted && run == _searchRun) setState(() => _searching = false);
    }
  }

  void _cancelDownload() {
    _attempt++;
    widget.onCancelDownload?.call();
    setState(() {
      _downloading = null;
      _errorMessage = null;
    });
  }

  Future<void> _download(PublicBook book) async {
    final attempt = ++_attempt;
    setState(() {
      _downloading = book;
      _errorMessage = null;
      _imported = null;
    });
    try {
      final imported = await widget.onDownload(book);
      if (mounted && attempt == _attempt) setState(() => _imported = imported);
    } on Exception {
      if (mounted && attempt == _attempt) {
        setState(() {
          _errorMessage = AppLocalizations.of(context)!
              .publicBookDownloadFailed;
        });
      }
    } finally {
      if (mounted && attempt == _attempt) setState(() => _downloading = null);
    }
  }

  Future<void> _openSourcePage(String page) async {
    setState(() => _errorMessage = null);
    try {
      if (await launchUrl(
        Uri.parse(page),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // Both platform errors and an unavailable browser use the inline message.
    }
    if (mounted) {
      setState(() {
        _errorMessage = AppLocalizations.of(context)!
            .publicBookSourceOpenFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final busy = _downloading != null;
    final books = _query.trim().isEmpty
        ? [
            for (final book in searchPublicBooks(
              '',
              Localizations.localeOf(context).languageCode,
            ))
              if (_language == PublicBookLanguage.all ||
                  book.language == _language.name)
                book,
          ]
        : _live;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .82,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: Text(
                  t.addBook,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                trailing: IconButton(
                  onPressed: busy
                      ? _cancelDownload
                      : () => Navigator.pop(context),
                  tooltip: t.cancel,
                  icon: const Icon(Icons.close),
                ),
              ),
              ListTile(
                onTap: busy ? null : widget.onPickFile,
                leading: const Icon(Icons.folder_open_outlined),
                title: Text(t.importBookFile),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: TextField(
                  enabled: !busy,
                  onChanged: _queryChanged,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: t.searchPublicBooks,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<PublicBookLanguage>(
                  key: const ValueKey('discovery-language'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: PublicBookLanguage.all,
                      label: Text(t.discoveryLanguageAll),
                    ),
                    ButtonSegment(
                      value: PublicBookLanguage.pt,
                      label: Text(t.discoveryLanguagePt),
                    ),
                    ButtonSegment(
                      value: PublicBookLanguage.en,
                      label: Text(t.discoveryLanguageEn),
                    ),
                  ],
                  selected: {_language},
                  onSelectionChanged: busy
                      ? null
                      : (value) => _languageChanged(value.first),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  t.discoveryGutenbergRights,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (books.any((b) => b.source == PublicBookSearch.wikisource))
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    t.discoveryWikisourceRights,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              TextButton.icon(
                key: const ValueKey('discovery-brazil-catalog'),
                onPressed: busy
                    ? null
                    : () => _openSourcePage(
                        PublicBookSearch.brazilianCatalog.toString(),
                      ),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(t.discoveryBrazilCatalog),
              ),
              if (_searching)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(t.discoverySearching),
                    ],
                  ),
                ),
              if (_searchFailed)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _searchTimedOut
                        ? t.discoverySearchTimedOut
                        : t.discoverySearchFailed,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_gutenbergUnavailable)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(t.discoveryGutenbergUnavailable),
                ),
              if (_imported case final imported?)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, imported),
                    child: Text(t.openBook),
                  ),
                ),
              if (_errorMessage case final message?)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: books.isEmpty
                    // "No results" is an answer: never while searching or after a failure.
                    ? _searching || _searchFailed
                          ? const SizedBox.shrink()
                          : Center(child: Text(t.noResults))
                    : ListView(
                        children: [
                          for (final book in books)
                            ListTile(
                              enabled: !busy,
                              title: Text(book.title),
                              isThreeLine: book.sourcePage != null,
                              subtitle: switch (book.sourcePage) {
                                final page? => Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (book.author.isNotEmpty)
                                      Text(book.author),
                                    TextButton(
                                      onPressed: busy
                                          ? null
                                          : () => _openSourcePage(page),
                                      child: Text(book.source),
                                    ),
                                  ],
                                ),
                                null => Text('${book.author} · ${book.source}'),
                              },
                              trailing: _downloading == book
                                  ? Text(t.downloading)
                                  : Text(book.format.name.toUpperCase()),
                              onTap: () => _download(book),
                            ),
                          if (_hasMore && _query.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: TextButton(
                                key: const ValueKey('discovery-more'),
                                onPressed: _searching || busy
                                    ? null
                                    : () => _runSearch(reset: false),
                                child: Text(t.discoveryMore),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
