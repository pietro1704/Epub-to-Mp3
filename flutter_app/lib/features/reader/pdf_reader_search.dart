part of 'pdf_reader_screen.dart';

/// Find in the document and the contents panel.
extension _PdfReaderSearch on _PdfReaderScreenState {
  Future<List<PdfHighlight>> _searchDocument(String query) async {
    final custom = widget.searchText;
    if (custom != null) return custom(query);
    final hits = <PdfHighlight>[];
    if (_controller.isReady) {
      for (final page in _controller.document.pages) {
        final text = (await pdfPageRawText(page))?.fullText;
        if (text == null) continue;
        for (final at in pdfSearchOffsets(text, query)) {
          hits.add(PdfHighlight(page.pageNumber - 1, at, at + query.length));
        }
      }
    }
    final seen = {for (final hit in hits) hit.page};
    hits.addAll(
      pdfOcrSearchHits(
        widget.filePath,
        query,
      ).where((hit) => !seen.contains(hit.page)),
    );
    hits.sort((a, b) => a.page != b.page ? a.page - b.page : a.start - b.start);
    return hits;
  }

  Future<void> _runSearch(String query) async {
    final text = query.trim();
    if (text.isEmpty) return;
    final hits = await _searchDocument(text);
    if (!mounted) return;
    _update(() {
      _hits = hits;
      _hitIndex = 0;
    });
    await _showHit();
  }

  Future<void> _stepHit(int delta) async {
    if (_hits.isEmpty) return;
    _update(() => _hitIndex = (_hitIndex + delta) % _hits.length);
    await _showHit();
  }

  Future<void> _showHit() async {
    _found = _hits.isEmpty ? null : _hits[_hitIndex];
    final hit = _found;
    if (hit != null) {
      _pageChanged(hit.page + 1);
      await _goToPage(hit.page + 1);
    }
    if (widget.viewerBuilder == null) _controller.invalidate();
  }

  void _closeSearch() {
    _found = null;
    _update(() {
      _searching = false;
      _hits = const [];
    });
    if (widget.viewerBuilder == null) _controller.invalidate();
  }

  Widget _searchBar() => Card(
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              key: const ValueKey('pdf-search-field'),
              controller: _searchField,
              focusNode: _searchFocus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              decoration: const InputDecoration(border: InputBorder.none),
            ),
          ),
        ),
        if (_hits.isNotEmpty) Text('${_hitIndex + 1} / ${_hits.length}'),
        IconButton(
          key: const ValueKey('pdf-search-previous'),
          tooltip: 'Previous match',
          onPressed: _hits.isEmpty ? null : () => _stepHit(_hits.length - 1),
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(
          key: const ValueKey('pdf-search-next'),
          tooltip: 'Next match',
          onPressed: _hits.isEmpty ? null : () => _stepHit(1),
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
        IconButton(
          tooltip: 'Close search',
          onPressed: _closeSearch,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
  Future<void> _loadContents() async {
    try {
      final rows = await widget.loadContents?.call() ?? const [];
      if (mounted && rows.isNotEmpty) _update(() => _contents = rows);
    } catch (_) {
      // No contents list is the same as a book without one.
    }
  }

  Future<void> _showContents() async {
    // A closing sheet gives focus back to its opener's field, keyboard included.
    _searchFocus.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    if (_contents.isEmpty && widget.parseContents != null) {
      try {
        final rows = await widget.parseContents!();
        if (!mounted) return;
        if (rows.isNotEmpty) _update(() => _contents = rows);
      } catch (_) {
        // A failing parse leaves the pages as the contents.
      }
    }
    // Without an outline or sections the contents are the pages, as on the iPhone.
    final rows = _contents.isNotEmpty
        ? _contents
        : [
            for (var page = 1; page <= (_total ?? 1); page++)
              PdfContentsRow(title: 'Page $page', level: 0, page: page),
          ];
    final page = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final row in rows)
              ListTile(
                key: ValueKey('pdf-contents-${row.page}'),
                contentPadding: EdgeInsets.only(left: 16.0 + 16 * row.level),
                title: Text(row.title),
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text('${row.page}'),
                ),
                onTap: () => Navigator.pop(context, row.page),
              ),
          ],
        ),
      ),
    );
    if (page != null) await _goToPage(page);
  }
}
