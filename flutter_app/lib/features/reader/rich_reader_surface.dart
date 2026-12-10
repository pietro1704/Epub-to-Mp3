import 'package:flutter/rendering.dart' show HitTestResult;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kDoubleTapTimeout, kLongPressTimeout, kPrimaryButton, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary, ScrollDirection, SelectedContent;
import 'package:flutter/rendering.dart' show SelectionStatus;
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart';
import '../../models/ebook_fulltext.dart';
import '../../views/reader_chapter_content.dart';
import '../../services/reader/narration_pairing.dart';
import 'reader_document_geometry.dart';
import 'reader_page_indicator.dart';

/// One rich document surface for scrolling and measured pagination. Changing
/// chrome geometry preserves its raw offset instead of rounding to a new page.
/// A saved highlight of the chapter: [range] is in source UTF-16 offsets.
class ReaderSavedHighlight {
  const ReaderSavedHighlight({
    required this.id,
    required this.range,
    required this.color,
  });
  final String id;
  final TextRange range;
  final Color color;
}

class RichReaderSurface extends StatefulWidget {
  const RichReaderSurface({
    super.key,
    required this.chapter,
    required this.settings,
    required this.background,
    required this.foreground,
    required this.bodyStyle,
    required this.headingStyle,
    this.onCenterTap,
    this.onAutoHideChrome,
    this.onNextChapter,
    this.maxColumnWidth,
    this.onPreviousChapter,
    this.onLinkTap,
    this.onVisibleTextOffset,
    this.onPlayFromHere,
    this.highlight,
    this.savedHighlights = const [],
    this.onHighlight,
    this.onAddNote,
this.onSetLanguage,
    this.onRemoveHighlight,
    this.initialSourceOffset = 0,
    this.followNarration = false,
    this.pairRequest = 0,
    this.onPairedChanged,
  });
  final FulltextChapter chapter;
  final int initialSourceOffset;
  final MirrorAppSettings settings;
  final Color background, foreground;
  final TextStyle bodyStyle, headingStyle;
  final VoidCallback? onCenterTap, onAutoHideChrome;
  final bool Function()? onNextChapter, onPreviousChapter;

  /// A tapped link in the chapter, with its href.
  final ValueChanged<String?>? onLinkTap;

  /// Width of the centered text column; the page and its edge zones keep the full width.
  final double? maxColumnWidth;
  final ValueChanged<int?>? onVisibleTextOffset;

  /// Offered as "Play from here" on selected text, with the source UTF-16
  /// offset of the selection start. Selection is enabled only when set.
  final ValueChanged<int>? onPlayFromHere;
  final TextRange? highlight;

  /// Saved highlights painted under the text; a selection over one offers
  /// removal instead of a new highlight.
  final List<ReaderSavedHighlight> savedHighlights;

  /// Selection actions, each given the selected source UTF-16 range.
  final ValueChanged<TextRange>? onHighlight, onAddNote, onSetLanguage;
  final ValueChanged<String>? onRemoveHighlight;

  /// "Follow spoken text": the page turns to the highlighted (spoken) sentence.
  final bool followNarration;

  /// Bumped to ask for the narrated page and to follow it again.
  final int pairRequest;

  /// Whether the page shows the spoken sentence (null: nothing is narrated).
  final ValueChanged<bool?>? onPairedChanged;

  @override
  State<RichReaderSurface> createState() => _RichReaderSurfaceState();

  /// Test seams: surface builds and characters scanned to turn a scroll offset into a
  /// scalar offset (the perf test counts work per scroll event).
  @visibleForTesting
  static int debugBuilds = 0;
  @visibleForTesting
  static int debugScalarScanned = 0;

}

class _RichReaderSurfaceState extends State<RichReaderSurface>
    with SingleTickerProviderStateMixin {
  final _content = GlobalKey();
  final _pageKey = GlobalKey();
  late final AnimationController _turnAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(_clearOutgoing);
      }
    });
  ui.Image? _outgoing;
  bool _outgoingForward = true;
  String _outgoingStyle = 'none';
  final _scroll = ScrollController();

  /// The scroll offset for the highlight painters: a scroll event repaints them without
  /// rebuilding the surface.
  final _offsetNotifier = ValueNotifier<double>(0);
  final _scalarIndex = _ScalarOffsetIndex();
  bool _followScheduled = false;
  ReaderDocumentGeometry? _boxesGeometry;
  Object? _savedBoxesKey;
  List<(List<Rect>, Color)> _savedBoxes = const [];
  TextRange? _highlightBoxesRange;
  List<Rect> _highlightBoxes = const [];
  final _focus = FocusNode();
  final _selection = SelectionListenerNotifier();
  ReaderDocumentGeometry? _geometry;
  Object? _signature;
  Object? _documentSignature;
  Widget? _document;
  Object? _textGeometry;
  int? _restoreSource;

  /// The restored position and the offset it was shown at, until the reader moves.
  /// A picture above it that decodes later pushes the text down; the next measurement
  /// shows the restored position again instead of saving the earlier text.
  (int, double)? _settlingRestore;
  double _height = 0;
  static const _verticalPadding = 16.0;
  bool _measurementPending = false;
  final NarrationPairing _pairing = NarrationPairing();
  bool? _publishedPairing;
  bool _forceFollow = false;

  /// The highlight when the force was requested: a remote jump asks before the audio (and so
  /// the highlight) has moved, so the force lasts until the highlight changes.
  TextRange? _forceFollowFrom;
  (Offset, Duration)? _tapDown;
  Timer? _mouseTap;
  /// Runs while a press is still young enough to be a swipe rather than a held selection drag.
  Timer? _swipeWindow;

  final _copySelection = ReaderCopySelectionDelegate();
  final _selectionChild = GlobalKey();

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

  bool get _paginated => widget.settings.readerLayout == ReaderLayout.paginated;
  bool get _screenTurns => widget.settings.readerLayout.turnsScreensOnEdgeTap;
  List<double> get _pages => _geometry?.pageOffsets(_height) ?? const [0];
  double get _offset => _scroll.hasClients ? _scroll.offset : 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_positionChanged);
    _restoreSource = widget.initialSourceOffset > 0
        ? _utf16Offset(widget.initialSourceOffset)
        : null;
  }

  @override
  void didUpdateWidget(covariant RichReaderSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pairRequest != widget.pairRequest) {
      _pairing.resume();
      _forceFollow = true;
      _forceFollowFrom = widget.highlight;
    }
    if (oldWidget.chapter.index != widget.chapter.index ||
        oldWidget.chapter.text != widget.chapter.text) {
      _geometry = null;
      _signature = null;
      _scalarIndex.reset();
      _pairing.resume();
      _restoreSource = widget.initialSourceOffset > 0
          ? _utf16Offset(widget.initialSourceOffset)
          : null;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  int _utf16Offset(int scalar) =>
      String.fromCharCodes(widget.chapter.text.runes.take(scalar)).length;

  void _positionChanged() {
    if (!mounted) return;
    final settling = _settlingRestore;
    if (settling != null && (_offset - settling.$2).abs() > 0.5) {
      _settlingRestore = null;
    }
    if (_geometry?.detached ?? false) {
      // A stale measurement reports no position (or the wrong one); measure again,
      // which reports the visible offset itself.
      _measure();
      setState(() {});
      return;
    }
    _offsetNotifier.value = _offset;
    final utf16 = _geometry?.sourceOffsetAt(_offset);
    final scalar = utf16 == null
        ? null
        : _scalarIndex.scalarAt(
            widget.chapter.text,
            utf16.clamp(0, widget.chapter.text.length),
          );
    widget.onVisibleTextOffset?.call(scalar);
    if (_paginated) {
      // The page indicator and the edge guards read the offset; a paginated surface only
      // moves by whole pages, so a rebuild per move is cheap.
      setState(() {});
    } else {
      _scheduleFollow();
    }
  }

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

  void _measure() {
    if (_measurementPending) return;
    _measurementPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementPending = false;
      if (!mounted) return;
      final render = _content.currentContext?.findRenderObject();
      if (render is! RenderBox || !render.hasSize) return;
      setState(
        () => _geometry = ReaderDocumentGeometry.measure(
          render,
          widget.chapter.text,
        ),
      );
      final settling = _settlingRestore;
      final restore =
          _restoreSource ??
          (settling != null && (_offset - settling.$2).abs() <= 0.5
              ? settling.$1
              : null);
      _restoreSource = null;
      _settlingRestore = null;
      if (restore != null && _scroll.hasClients) {
        final box = _geometry!
            .boxesFor(TextRange(start: restore, end: restore + 1))
            .firstOrNull;
        if (box != null) {
          final target = _paginated
              ? _pages.lastWhere(
                  (pageStart) => pageStart <= box.center.dy,
                  orElse: () => box.top,
                )
              : box.top;
          _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
          _settlingRestore = (restore, _offset);
        }
      }
      // Blank space above a picture is not a page: the first one starts at it.
      final first = _paginated ? _pages.firstOrNull : null;
      if (first != null && _scroll.hasClients && _offset < first - 0.5) {
        _scroll.jumpTo(math.min(first, _scroll.position.maxScrollExtent));
      }
      final utf16 = _geometry?.sourceOffsetAt(_offset);
      widget.onVisibleTextOffset?.call(
        utf16 == null
            ? null
            : _scalarIndex.scalarAt(widget.chapter.text, utf16),
      );
    });
  }

  bool _isLinkAt(PointerEvent event) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, event.viewId);
    return result.path.any((entry) {
      final target = entry.target;
      return target is TextSpan && target.recognizer != null;
    });
  }

  /// A single tap on the page: the centre toggles the chrome, the sides turn the page.
  void _tapAt(Offset position, double width) {
    if (!_paginated && !_screenTurns) {
      widget.onCenterTap?.call();
      return;
    }
    final x = position.dx / width;
    if (x < .2) {
      _turn(false);
    } else if (x > .8) {
      _turn(true);
    } else {
      widget.onCenterTap?.call();
    }
  }

  /// Whether a finger lifted at [up] after going down at [down] was a quick sideways swipe.
  ///
  /// Read from raw pointers like the tap: on Android the [SelectionArea] touch recognizer
  /// (TapAndHorizontalDrag, eager on that platform) won the horizontal drag arena, so a
  /// drag recognizer never turned the page on the A8 (2026-12-06). A held press that then
  /// moves (more than [kLongPressTimeout]) extends a selection instead; a mouse drag
  /// selects text, as on macOS.
  bool _isSwipe((Offset, Duration) down, PointerUpEvent up) {
    if (!_paginated && !_screenTurns) return false;
    if (up.kind == PointerDeviceKind.mouse) return false;
    if (_swipeWindow?.isActive != true) return false;
    final delta = up.localPosition - down.$1;
    return delta.dx.abs() >= _swipeDistance && delta.dx.abs() > delta.dy.abs() * 1.5;
  }

  static const _swipeDistance = 40.0;

  /// The text recognizer also took the swipe as a selection drag; a page turn keeps no selection.
  void _dropSwipeSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final region = _selectionChild.currentContext
          ?.findAncestorStateOfType<SelectableRegionState>();
      region
        ?..clearSelection()
        ..hideToolbar();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// A sideways swipe turns the page when paginated; in per-chapter scrolling it goes to the neighbouring chapter.
  void _sideSwipe(bool forward) {
    if (_paginated) {
      _turn(forward);
      return;
    }
    _pairing.suspendAfterManualTurn();
    if (forward) {
      widget.onNextChapter?.call();
    } else {
      widget.onPreviousChapter?.call();
    }
    widget.onAutoHideChrome?.call();
  }

  void _turn(bool forward) {
    _pairing.suspendAfterManualTurn();
    _forceFollow = false;
    final pages = _pages;
    if ((pages.isEmpty || !_paginated) && _scroll.hasClients) {
      // Fell back to scrolling (a fragment taller than the page, Apple #1391):
      // an edge tap moves one screen with a line of overlap; only at either
      // end does it go to the neighbouring chapter.
      final position = _scroll.position;
      final line = (widget.bodyStyle.fontSize ?? 18) *
          (widget.bodyStyle.height ?? 1.5);
      final step = math.max(_height - line, _height / 2);
      final atEnd = forward
          ? _scroll.offset >= position.maxScrollExtent - 0.5
          : _scroll.offset <= position.minScrollExtent + 0.5;
      if (atEnd) {
        if (forward) {
          widget.onNextChapter?.call();
        } else {
          widget.onPreviousChapter?.call();
        }
      } else {
        _scroll.jumpTo((_scroll.offset + (forward ? step : -step))
            .clamp(position.minScrollExtent, position.maxScrollExtent));
      }
      widget.onAutoHideChrome?.call();
      return;
    }
    final target = forward
        ? pages.where((offset) => offset > _offset + 0.5).firstOrNull
        : pages.reversed.where((offset) => offset < _offset - 0.5).firstOrNull;
    if (target == null) {
      if (forward) {
        widget.onNextChapter?.call();
      } else {
        widget.onPreviousChapter?.call();
      }
    } else if (_scroll.hasClients) {
      _goToPage(target.clamp(0, _scroll.position.maxScrollExtent).toDouble(), forward);
    }
    widget.onAutoHideChrome?.call();
  }

  void _clearOutgoing() {
    _outgoing?.dispose();
    _outgoing = null;
  }

  /// Moves to another page, animating the outgoing page away like the 16e
  /// (flip or slide) unless the style is Normal or motion is reduced.
  void _goToPage(double target, bool forward) {
    final style = widget.settings.readerPageTurnStyle;
    final boundary = _pageKey.currentContext?.findRenderObject();
    if (style == 'none' ||
        MediaQuery.disableAnimationsOf(context) ||
        boundary is! RenderRepaintBoundary ||
        !boundary.hasSize) {
      _scroll.jumpTo(target);
      return;
    }
    final snapshot = boundary.toImageSync(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    _scroll.jumpTo(target);
    setState(() {
      _clearOutgoing();
      _outgoing = snapshot;
      _outgoingForward = forward;
      _outgoingStyle = style;
    });
    _turnAnimation.forward(from: 0);
  }

  Widget _withTurnOverlay(Widget page, Size size) {
    final image = _outgoing;
    if (image == null) return page;
    return Stack(
      children: [
        page,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: AnimatedBuilder(
                animation: _turnAnimation,
                builder: (context, _) {
                  final t = Curves.easeInOut.transform(_turnAnimation.value);
                  final old = RawImage(
                    image: image,
                    scale: MediaQuery.devicePixelRatioOf(context),
                    width: size.width,
                    height: size.height,
                    fit: BoxFit.fill,
                  );
                  if (_outgoingStyle == 'slide') {
                    return Transform.translate(
                      offset: Offset((_outgoingForward ? -1 : 1) * size.width * t, 0),
                      child: old,
                    );
                  }
                  return Transform(
                    alignment: _outgoingForward ? Alignment.centerLeft : Alignment.centerRight,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0012)
                      ..rotateY((_outgoingForward ? -1 : 1) * math.pi / 2 * t),
                    child: Opacity(opacity: 1 - .4 * t, child: old),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      RichReaderSurface.debugBuilds++;
      final media = MediaQuery.of(context);
      final column = widget.maxColumnWidth;
      final gutter = column == null || constraints.maxWidth <= column
          ? 0.0
          : (constraints.maxWidth - column) / 2;
      final textGeometry = (
        constraints.maxWidth,
        widget.bodyStyle.fontSize,
        widget.bodyStyle.fontFamily,
        widget.bodyStyle.height,
        widget.settings.readerOverrideFontSize,
        widget.settings.readerOverrideFontFamily,
        widget.settings.readerOverrideLineSpacing,
        widget.settings.readerMargin,
        media.textScaler,
      );
      if (_textGeometry != null && _textGeometry != textGeometry) {
        _restoreSource = _geometry?.sourceOffsetAt(_offset);
      }
      _textGeometry = textGeometry;
      // Whole device pixels: a half-pixel viewport edge lets the top of the next line
      // leak under the guard as a faint sliver.
      final pixelRatio = MediaQuery.devicePixelRatioOf(context);
      _height =
          ((constraints.maxHeight -
                      (widget.settings.readerShowPageNumbers && _paginated
                          ? 28
                          : 0)) *
                  pixelRatio)
              .floorToDouble() /
          pixelRatio;
      // Like the 16e, an image taller than a page is capped to the usable page height.
      final maxImageHeight = _paginated
          ? math.max(0.0, _height - 2 * _verticalPadding)
          : null;
      final documentSignature = (
        widget.chapter.html,
        widget.chapter.css,
        widget.bodyStyle,
        widget.settings.readerOverrideFontFamily,
        widget.settings.readerOverrideFontSize,
        widget.settings.readerOverrideLineSpacing,
        widget.settings.readerOverrideAlignment,
        maxImageHeight,
      );
      if (_documentSignature != documentSignature) {
        _documentSignature = documentSignature;
        _document = ReaderHtmlChapterContent(
          html: widget.chapter.html!,
          css: widget.chapter.css,
          onLinkTap: widget.onLinkTap,
          settings: widget.settings,
          bg: widget.background,
          fg: widget.foreground,
          bodyStyle: widget.bodyStyle,
          headingStyle: widget.headingStyle,
          maxImageHeight: maxImageHeight,
        );
      }
      final signature = (
        constraints.biggest,
        widget.chapter.html,
        widget.bodyStyle,
        widget.settings.readerMargin,
        media.textScaler,
        widget.settings.readerLayout,
      );
      if (_signature != signature) {
        _signature = signature;
        _measure();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followNarration();
      });
      final pages = _pages;
      final guarded = _paginated && pages.isNotEmpty;
      final (top, bottom) = guarded
          ? _geometry?.edgeGuards(_offset, _height) ?? (0.0, 0.0)
          : (0.0, 0.0);
      final page = pages.lastIndexWhere((offset) => offset <= _offset + 0.5);
      return Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent || !_paginated) {
            return KeyEventResult.ignored;
          }
          if ([
            LogicalKeyboardKey.arrowRight,
            LogicalKeyboardKey.pageDown,
            LogicalKeyboardKey.space,
          ].contains(event.logicalKey)) {
            _turn(true);
            return KeyEventResult.handled;
          }
          if ([
            LogicalKeyboardKey.arrowLeft,
            LogicalKeyboardKey.pageUp,
          ].contains(event.logicalKey)) {
            _turn(false);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: ColoredBox(
          color: widget.background,
          child: Column(
            children: [
              SizedBox(
                height: _height,
                // A raw pointer tap: the SelectionArea below wins the tap gesture
                // arena, so a GestureDetector tap never fired on touch (A8 2026-11-25).
                child: Listener(
                  onPointerDown: (event) {
                    // A second click of a double-click selects a word; the first one must not tap.
                    _mouseTap?.cancel();
                    _swipeWindow?.cancel();
                    _swipeWindow = Timer(kLongPressTimeout, () {});
                    _tapDown = event.buttons == kPrimaryButton
                        ? (event.localPosition, event.timeStamp)
                        : null;
                  },
                  onPointerCancel: (_) => _tapDown = null,
                  onPointerUp: (event) {
                    final down = _tapDown;
                    _tapDown = null;
                    if (down != null && _isSwipe(down, event)) {
                      _sideSwipe(event.localPosition.dx < down.$1.dx);
                      _dropSwipeSelection();
                      return;
                    }
                    if (down == null ||
                        (event.localPosition - down.$1).distance > kTouchSlop ||
                        event.timeStamp - down.$2 >= kLongPressTimeout) {
                      return;
                    }
                    // A link wins over the page-turn zones and the chrome toggle.
                    if (_isLinkAt(event)) return;
                    if (event.kind == PointerDeviceKind.mouse) {
                      final position = event.localPosition;
                      _mouseTap = Timer(kDoubleTapTimeout, () => _tapAt(position, constraints.maxWidth));
                    } else {
                      _tapAt(event.localPosition, constraints.maxWidth);
                    }
                  },
                  // A touch swipe turns the page from the raw pointers (see [_isSwipe]); a trackpad
                  // swipe arrives as pan/zoom, so it keeps a drag recognizer. A mouse drag selects
                  // text instead, as on macOS.
                  child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  supportedDevices: const {PointerDeviceKind.trackpad},
                  onHorizontalDragEnd: _paginated || _screenTurns
                      ? (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          if (velocity.abs() > 150) {
                            _sideSwipe(velocity < 0);
                          }
                        }
                      : null,
                  child: _withTurnOverlay(
                    RepaintBoundary(
                      key: _pageKey,
                      child: Stack(
                    children: [
                      NotificationListener<UserScrollNotification>(
                        // Scrolling by hand (continuous layout) suspends following.
                        onNotification: (notification) {
                          if (!_paginated &&
                              notification.direction != ScrollDirection.idle) {
                            _pairing.suspendAfterManualTurn();
                          }
                          return false;
                        },
                        child: SingleChildScrollView(
                          key: const ValueKey('rich-reader-viewport'),
                          controller: _scroll,
                          physics: guarded
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          child: Column(
                            children: [
                              NotificationListener<
                                SizeChangedLayoutNotification
                              >(
                                onNotification: (_) {
                                  _measure();
                                  return false;
                                },
                                child: SizeChangedLayoutNotifier(
                                  child: Padding(
                                    key: _content,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: widget.settings.readerMargin + gutter,
                                      vertical: _verticalPadding,
                                    ),
                                    child: _selectableDocument(),
                                  ),
                                ),
                              ),
                              if (_paginated) SizedBox(height: _height),
                            ],
                          ),
                        ),
                      ),
                      if (widget.savedHighlights.isNotEmpty && _geometry != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _SavedHighlightsPainter(
                                _boxesOfSaved(_geometry!),
                                _offsetNotifier,
                              ),
                            ),
                          ),
                        ),
                      if (widget.highlight != null && _geometry != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _ReaderHighlightPainter(
                                _boxesOfHighlight(_geometry!, widget.highlight!),
                                _offsetNotifier,
                              ),
                            ),
                          ),
                        ),
                      if (top > 0)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: top,
                          child: IgnorePointer(
                            child: ColoredBox(color: widget.background),
                          ),
                        ),
                      if (bottom > 0)
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          height: bottom,
                          child: IgnorePointer(
                            child: ColoredBox(color: widget.background),
                          ),
                        ),
                    ],
                  ),
                    ),
                    Size(constraints.maxWidth, _height),
                  ),
                  ),
                ),
              ),
              if (_paginated && widget.settings.readerShowPageNumbers)
                SizedBox(
                  height: 28,
                  child: Center(
                    child: ReaderPageIndicator(
                      page: page < 0 ? 1 : page + 1,
                      pages: pages.isEmpty ? 1 : pages.length,
                      background: widget.background,
                      foreground: widget.foreground,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    _mouseTap?.cancel();
    _swipeWindow?.cancel();
    _turnAnimation.dispose();
    _clearOutgoing();
    _selection.dispose();
    _scroll.dispose();
    _offsetNotifier.dispose();
    _focus.dispose();
    _copySelection.dispose();
    super.dispose();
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
