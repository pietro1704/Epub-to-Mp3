part of 'rich_reader_surface.dart';

/// Selection of the chapter text and its context menu (copy, highlight, "Play from here").
extension _RichReaderSelection on _RichReaderSurfaceState {
  /// The chapter text made selectable, with "Play from here" on a selection.
  Widget? _selectableDocument() {
    final document = _document;
    if (document == null || widget.onPlayFromHere == null) return document;
    return SelectionArea(
      contextMenuBuilder: _contextMenu,
      child: SelectionListener(
        key: _selectionChild,
        selectionNotifier: _selection,
        child: SelectionContainer(delegate: _copySelection, child: document),
      ),
    );
  }

  Widget _contextMenu(BuildContext context, SelectableRegionState region) {
    final items = [...region.contextMenuButtonItems];
    final selected =
        _selection.registered &&
        _selection.selection.status == SelectionStatus.uncollapsed;
    if (selected) {
      final range = _selectionSourceRange();
      final overlapping = range == null
          ? null
          : widget.savedHighlights
                .where((h) => h.range.start < range.end && range.start < h.range.end)
                .firstOrNull;
      void act(VoidCallback call) {
        region.hideToolbar();
        region.clearSelection();
        call();
      }
      final t = AppLocalizations.of(context)!;
      final extras = [
        if (range != null && overlapping != null && widget.onRemoveHighlight != null)
          ContextMenuButtonItem(
            label: t.readerRemoveHighlight,
            onPressed: () => act(() => widget.onRemoveHighlight!(overlapping.id)),
          ),
        if (range != null && overlapping == null && widget.onHighlight != null)
          ContextMenuButtonItem(
            label: t.readerHighlight,
            onPressed: () => act(() => widget.onHighlight!(range)),
          ),
        if (range != null && widget.onAddNote != null)
          ContextMenuButtonItem(
            label: t.readerAddNote,
            onPressed: () => act(() => widget.onAddNote!(range)),
          ),
        if (range != null && widget.onSetLanguage != null)
          ContextMenuButtonItem(
            label: t.readerPassageLanguage,
            onPressed: () => act(() => widget.onSetLanguage!(range)),
          ),
      ];
      items.insertAll(0, extras);
      items.insert(
        0,
        ContextMenuButtonItem(
          label: AppLocalizations.of(context)!.readerPlayFromHere,
          onPressed: () {
            // Read the selection first, then leave selection mode: clear it and
            // close the action bar before playback starts from that point.
            final offset = _selectionStartOffset();
            region.hideToolbar();
            region.clearSelection();
            if (offset != null) widget.onPlayFromHere?.call(offset);
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: items,
    );
  }

  TextRange? _selectionSourceRange() {
    final range = _selection.registered ? _selection.selection.range : null;
    final geometry = _geometry;
    if (range == null || geometry == null) return null;
    final low = range.startOffset < range.endOffset ? range.startOffset : range.endOffset;
    final high = range.startOffset < range.endOffset ? range.endOffset : range.startOffset;
    final start = geometry.sourceOffsetForContentOffset(low);
    final end = geometry.sourceOffsetForContentOffset(high);
    if (start == null || end == null || end <= start) return null;
    return TextRange(start: start, end: end);
  }

  int? _selectionStartOffset() {
    final range = _selection.registered ? _selection.selection.range : null;
    if (range == null) return null;
    final start = range.startOffset < range.endOffset
        ? range.startOffset
        : range.endOffset;
    return _geometry?.playbackOffsetForContentOffset(start, widget.chapter.text);
  }
}

/// Builds the text that a selection of the chapter copies, without the runs that only
/// draw the publisher's indent. Selection offsets still count them.
class ReaderCopySelectionDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    if (content == null) return null;
    return SelectedContent(
      plainText: content.plainText.replaceAll(readerIndentSpace, ''),
    );
  }
}

/// Unicode scalar count of a chapter prefix, advanced from the previous answer so a scroll
/// event costs the distance scrolled, not the length of the chapter.
class _ScalarOffsetIndex {
  String? _text;
  int _utf16 = 0;
  int _scalar = 0;

  void reset() => _text = null;

  int scalarAt(String text, int utf16) {
    // A cut inside a surrogate pair counts the lone half as one scalar, as a prefix would.
    if (utf16 > 0 &&
        utf16 < text.length &&
        _isHigh(text.codeUnitAt(utf16 - 1)) &&
        _isLow(text.codeUnitAt(utf16))) {
      return scalarAt(text, utf16 - 1) + 1;
    }
    if (!identical(_text, text)) {
      _text = text;
      _utf16 = 0;
      _scalar = 0;
    }
    if (utf16 > _utf16) {
      _scalar += text.substring(_utf16, utf16).runes.length;
      RichReaderSurface.debugScalarScanned += utf16 - _utf16;
    } else if (utf16 < _utf16) {
      _scalar -= text.substring(utf16, _utf16).runes.length;
      RichReaderSurface.debugScalarScanned += _utf16 - utf16;
    }
    _utf16 = utf16;
    return _scalar;
  }

  static bool _isHigh(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  static bool _isLow(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}
