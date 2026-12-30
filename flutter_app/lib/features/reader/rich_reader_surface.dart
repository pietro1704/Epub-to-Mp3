import 'embedded_reader_probe.dart';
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
import 'reader_chapter_content.dart';
import 'narration_pairing.dart';
import 'reader_document_geometry.dart';
import 'page_curl.dart';
import 'reader_page_indicator.dart';

part 'rich_reader_highlights.dart';
part 'rich_reader_page_turns.dart';
part 'rich_reader_selection.dart';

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
    this.embedded = false,
    this.onContentHeight,
    this.probe,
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

  /// Continuous scroll across chapters: no scroll view of its own. The surface takes the
  /// height of its text, the parent scrolls, and the height is reported.
  final bool embedded;
  final ValueChanged<double>? onContentHeight;

  /// Embedded only: translates heights to text offsets and back.
  final EmbeddedReaderProbe? probe;

  @override
  State<RichReaderSurface> createState() => _RichReaderSurfaceState();

  /// Test seams: surface builds and characters scanned to turn a scroll offset into a
  /// scalar offset (the perf test counts work per scroll event).
  @visibleForTesting
  static int debugBuilds = 0;
  @visibleForTesting
  static int debugScalarScanned = 0;

}

/// How long the page moves; the same values as `PageTurnTiming` on Apple.
abstract final class PageTurnTiming {
  /// A whole turn, from a tap, a key or a swipe.
  static const turn = Duration(milliseconds: 200);

  /// The rest of the way after the finger lets the sheet go.
  static const release = Duration(milliseconds: 140);
}

class _RichReaderSurfaceState extends State<RichReaderSurface>
    with TickerProviderStateMixin {
  final _content = GlobalKey();
  final _pageKey = GlobalKey();
  late final AnimationController _turnAnimation = AnimationController(
    vsync: this,
    duration: PageTurnTiming.turn,
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(_clearOutgoing);
      }
    });
  ui.Image? _outgoing;

  /// An interactive page curl in progress: the lifted page, where the finger is and
  /// the offset to return to when the turn is let go.
  ui.Image? _curlPage;
  bool _curlForward = true;
  double _curlX = 0;
  double _curlRestore = 0;
  Offset? _curlStart;
  late final AnimationController _curlAnimation = AnimationController(vsync: this);
  Tween<double> _curlTween = Tween(begin: 0, end: 0);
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

  void _update(VoidCallback update) => setState(update);

  bool get _paginated => widget.settings.readerLayout == ReaderLayout.paginated;
  bool get _screenTurns => widget.settings.readerLayout.turnsScreensOnEdgeTap;
  List<double> get _pages => _geometry?.pageOffsets(_height) ?? const [0];
  double get _offset => _scroll.hasClients ? _scroll.offset : 0;

  @override
  void initState() {
    super.initState();
    _attachProbe();
    _scroll.addListener(_positionChanged);
    _restoreSource = widget.initialSourceOffset > 0
        ? _utf16Offset(widget.initialSourceOffset)
        : null;
  }

  @override
  void didUpdateWidget(covariant RichReaderSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.probe != widget.probe) {
      oldWidget.probe?.detach();
      _attachProbe();
    }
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

  void _attachProbe() => widget.probe?.attach(
    scalarAt: (y) {
      final utf16 = _geometry?.sourceOffsetAt(y);
      return utf16 == null
          ? null
          : _scalarIndex.scalarAt(
              widget.chapter.text,
              utf16.clamp(0, widget.chapter.text.length),
            );
    },
    yOf: (scalar) => _geometry
        ?.boxesFor(
          TextRange(start: _utf16Offset(scalar), end: _utf16Offset(scalar) + 1),
        )
        .firstOrNull
        ?.top,
  );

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
      if (widget.embedded) {
        final box = _pageKey.currentContext?.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          widget.onContentHeight?.call(box.size.height);
        }
      }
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
      _height = widget.embedded
          ? 0
          : ((constraints.maxHeight -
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
                height: widget.embedded ? null : _height,
                // A raw pointer tap: the SelectionArea below wins the tap gesture
                // arena, so a GestureDetector tap never fired on touch (A8 2026-11-25).
                child: Listener(
                  onPointerMove: (event) => _curlMove(event, constraints.maxWidth),
                  onPointerDown: (event) {
                    _curlStart = _curlCanStart(event) ? event.localPosition : null;
                    // A second click of a double-click selects a word; the first one must not tap.
                    _mouseTap?.cancel();
                    _swipeWindow?.cancel();
                    _swipeWindow = Timer(kLongPressTimeout, () {});
                    _tapDown = event.buttons == kPrimaryButton
                        ? (event.localPosition, event.timeStamp)
                        : null;
                  },
                  onPointerCancel: (_) {
                    _tapDown = null;
                    _curlEnd(constraints.maxWidth, cancelled: true);
                  },
                  onPointerUp: (event) {
                    if (_curlEnd(constraints.maxWidth)) {
                      _tapDown = null;
                      return;
                    }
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
                        child: _viewport(
                          guarded: guarded,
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

  Widget _viewport({required bool guarded, required Widget child}) =>
      widget.embedded
      ? child
      : SingleChildScrollView(
          key: const ValueKey('rich-reader-viewport'),
          controller: _scroll,
          physics: guarded ? const NeverScrollableScrollPhysics() : null,
          child: child,
        );

  @override
  void dispose() {
    widget.probe?.detach();
    _mouseTap?.cancel();
    _swipeWindow?.cancel();
    _turnAnimation.dispose();
    _curlAnimation.dispose();
    _curlPage?.dispose();
    _clearOutgoing();
    _selection.dispose();
    _scroll.dispose();
    _offsetNotifier.dispose();
    _focus.dispose();
    _copySelection.dispose();
    super.dispose();
  }
}
