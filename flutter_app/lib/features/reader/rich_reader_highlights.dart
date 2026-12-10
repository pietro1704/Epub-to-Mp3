part of 'rich_reader_surface.dart';

/// The narration and saved highlights: their boxes, painters and the follow that keeps
/// the spoken sentence on screen.
extension _RichReaderHighlights on _RichReaderSurfaceState {
  /// One narration follow per frame, however many scroll events arrived.
  void _scheduleFollow() {
    if (_followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (mounted) _followNarration();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  List<Rect> _boxesOfHighlight(ReaderDocumentGeometry geometry, TextRange range) {
    _resetBoxesFor(geometry);
    if (_highlightBoxesRange != range) {
      _highlightBoxesRange = range;
      _highlightBoxes = geometry.boxesFor(range);
    }
    return _highlightBoxes;
  }

  List<(List<Rect>, Color)> _boxesOfSaved(ReaderDocumentGeometry geometry) {
    _resetBoxesFor(geometry);
    if (!identical(_savedBoxesKey, widget.savedHighlights)) {
      _savedBoxesKey = widget.savedHighlights;
      _savedBoxes = [
        for (final h in widget.savedHighlights) (geometry.boxesFor(h.range), h.color),
      ];
    }
    return _savedBoxes;
  }

  void _resetBoxesFor(ReaderDocumentGeometry geometry) {
    if (identical(_boxesGeometry, geometry)) return;
    _boxesGeometry = geometry;
    _savedBoxesKey = null;
    _highlightBoxesRange = null;
  }

  /// Keeps the page on the spoken sentence (see [NarrationPairing]).
  void _followNarration() {
    final highlight = widget.highlight;
    final geometry = _geometry;
    if (highlight == null || geometry == null || !_scroll.hasClients) {
      _publishPairing(null);
      return;
    }
    final top = _boxesOfHighlight(geometry, highlight).firstOrNull?.top;
    final pages = _pages;
    if (top == null || pages.isEmpty) {
      _publishPairing(null);
      return;
    }
    int pageOf(double y) {
      final index = pages.lastIndexWhere((offset) => offset <= y + 0.5);
      return index < 0 ? 0 : index;
    }

    final shown = pageOf(_offset);
    final narrated = pageOf(top);
    final target = _pairing.targetPage(
      shown: shown,
      narrated: narrated,
      follow: widget.followNarration || _forceFollow,
    );
    if (highlight != _forceFollowFrom) _forceFollow = false;
    if (target != null) {
      _scroll.jumpTo(pages[target].clamp(0, _scroll.position.maxScrollExtent));
    }
    _publishPairing(
      target != null
          ? true
          : NarrationPairing.paired(shown: shown, narrated: narrated),
    );
  }

  void _publishPairing(bool? paired) {
    if (paired == _publishedPairing) return;
    _publishedPairing = paired;
    widget.onPairedChanged?.call(paired);
  }
}

class _SavedHighlightsPainter extends CustomPainter {
  _SavedHighlightsPainter(this.groups, this.offset) : super(repaint: offset);
  final List<(List<Rect>, Color)> groups;
  final ValueListenable<double> offset;
  @override
  void paint(Canvas canvas, Size size) {
    for (final (boxes, color) in groups) {
      final paint = Paint()..color = color;
      for (final box in boxes) {
        canvas.drawRect(box.shift(Offset(0, -offset.value)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SavedHighlightsPainter oldDelegate) =>
      !identical(groups, oldDelegate.groups) || offset != oldDelegate.offset;
}

class _ReaderHighlightPainter extends CustomPainter {
  _ReaderHighlightPainter(this.boxes, this.offset) : super(repaint: offset);
  final List<Rect> boxes;
  final ValueListenable<double> offset;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0x55ffcc00);
    for (final box in boxes) {
      canvas.drawRect(box.shift(Offset(0, -offset.value)), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ReaderHighlightPainter oldDelegate) =>
      !identical(boxes, oldDelegate.boxes) || offset != oldDelegate.offset;
}
