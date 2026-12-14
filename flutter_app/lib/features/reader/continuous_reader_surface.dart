import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'reader_scroll_planner.dart';

/// Lets the owner move a [ContinuousReaderSurface] to a chapter position (opening a book at its
/// saved place, a contents jump).
class ContinuousReaderController {
  void Function(ReaderScrollPosition position)? _jump;

  void jumpTo(ReaderScrollPosition position) => _jump?.call(position);

  Future<void> Function(ReaderScrollPosition playing)? _follow;
  VoidCallback? _resume;

  /// Narration follow: scrolls the playing line into view, mounting its chapter first. Held
  /// while the reader scrolled by hand recently (see [resumeFollowing]).
  Future<void> follow(ReaderScrollPosition playing) async => _follow?.call(playing);

  /// Following again after a manual scroll (a "go to the narrated page" request).
  void resumeFollowing() => _resume?.call();
}

/// Whole-book scrolling: the chapters of the shared planner's window stacked in one scroll.
/// The planner (converter-core) decides which chapters stay mounted and which chapter and
/// offset the top edge belongs to; this widget measures, scrolls and keeps the text under the
/// top edge still when the window moves.
class ContinuousReaderSurface extends StatefulWidget {
  const ContinuousReaderSurface({
    super.key,
    required this.chapterCount,
    required this.initial,
    required this.chapterBuilder,
    this.planner,
    this.estimate = 1200,
    this.onPosition,
    this.controller,
  });

  final int chapterCount;
  final ReaderScrollPosition initial;

  /// Builds a chapter at its natural height (an embedded reader surface).
  final Widget Function(BuildContext context, int chapter) chapterBuilder;
  final ReaderScrollPlanner? planner;

  /// Height assumed for a chapter that has not been measured yet.
  final double estimate;
  final ValueChanged<ReaderScrollPosition>? onPosition;
  final ContinuousReaderController? controller;

  @override
  State<ContinuousReaderSurface> createState() => _ContinuousReaderSurfaceState();
}

class _ContinuousReaderSurfaceState extends State<ContinuousReaderSurface> {
  final _controller = ScrollController();
  late final ReaderScrollPlanner _planner = widget.planner ?? ReaderScrollPlanner.instance;
  late final List<double?> _heights = List.filled(widget.chapterCount, null);
  late ReaderScrollPosition _position = widget.initial;
  ScrollWindow? _window;
  bool _anchoring = false;
  bool _resolving = false;
  bool _resolveAgain = false;

  /// A new window is laid out but the position is not back under the top edge yet: the
  /// offset still belongs to the old window, so it must not be resolved.
  bool _settling = false;
  DateTime? _lastDrag;

  /// How long a manual scroll keeps narration follow from moving the page.
  static const _manualHold = Duration(seconds: 8);

  double get _viewport =>
      _controller.hasClients ? _controller.position.viewportDimension : widget.estimate;

  @override
  void initState() {
    super.initState();
    widget.controller?._jump = _jumpTo;
    widget.controller?._follow = _follow;
    widget.controller?._resume = () => _lastDrag = null;
    _replan();
  }

  void _jumpTo(ReaderScrollPosition position) {
    _position = position;
    final before = _window;
    _replan().then((_) {
      // The window may be the same one: only the offset moves then.
      if (mounted && _window == before) _anchor();
    });
  }

  Future<void> _replan() async {
    final window = await _planner.planWindow(
      chapterCount: widget.chapterCount,
      position: _position,
      heights: _heights,
      estimate: widget.estimate,
      viewport: _viewport,
    );
    if (!mounted || window == null || window == _window) return;
    _settling = true;
    setState(() => _window = window);
    SchedulerBinding.instance.addPostFrameCallback((_) => _anchor());
  }

  /// Puts the current position back under the top edge after the content above it changed.
  Future<void> _anchor() async {
    final window = _window;
    if (window == null || !mounted) return;
    try {
      final offset = await _planner.windowOffset(
        window: window,
        heights: _heights,
        estimate: widget.estimate,
        position: _position,
      );
      if (offset == null || !mounted || !_controller.hasClients) return;
      final target = offset.clamp(0.0, _controller.position.maxScrollExtent);
      if ((_controller.offset - target).abs() <= 0.5) return;
      _anchoring = true;
      _controller.jumpTo(target);
      _anchoring = false;
    } finally {
      _settling = false;
    }
  }

  Future<void> _follow(ReaderScrollPosition playing) async {
    final window = _window;
    if (window == null || _settling || !_controller.hasClients) return;
    final last = _lastDrag;
    final action = await _planner.follow(
      chapterCount: widget.chapterCount,
      window: window,
      heights: _heights,
      estimate: widget.estimate,
      viewport: _viewport,
      windowOffset: _controller.offset,
      playing: playing,
      userScrolledRecently: last != null && DateTime.now().difference(last) < _manualHold,
    );
    if (!mounted || action is! FollowScrollTo) return;
    if (action.window == _window) {
      await _controller.animateTo(
        action.windowOffset.clamp(0.0, _controller.position.maxScrollExtent),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
      return;
    }
    // The playing chapter is outside the window: mount around it, then place the line.
    _settling = true;
    _position = action.position;
    setState(() => _window = action.window);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _settling = false;
      if (!mounted || !_controller.hasClients) return;
      _anchoring = true;
      _controller.jumpTo(
        action.windowOffset.clamp(0.0, _controller.position.maxScrollExtent),
      );
      _anchoring = false;
      _resolve();
    });
  }

  void _measured(int chapter, double height) {
    if (_heights[chapter] == height) return;
    _heights[chapter] = height;
    _anchor();
  }

  bool _onScroll(ScrollNotification notification) {
    if (_anchoring || _settling || notification.depth != 0) return false;
    if (notification is ScrollUpdateNotification && notification.dragDetails != null) {
      _lastDrag = DateTime.now();
    }
    if (notification is ScrollUpdateNotification || notification is ScrollEndNotification) {
      _resolve();
    }
    return false;
  }

  Future<void> _resolve() async {
    if (_settling) return;
    if (_resolving) {
      _resolveAgain = true;
      return;
    }
    _resolving = true;
    final window = _window;
    if (window != null && _controller.hasClients) {
      final position = await _planner.resolve(
        window: window,
        heights: _heights,
        estimate: widget.estimate,
        windowOffset: _controller.offset,
      );
      if (mounted && position != null) {
        final moved = position.chapter != _position.chapter;
        _position = position;
        widget.onPosition?.call(position);
        if (moved) {
          _resolveAgain = false;
          await _replan();
        }
      }
    }
    _resolving = false;
    if (_resolveAgain && mounted) {
      _resolveAgain = false;
      _resolve();
    }
  }

  /// A sideways fling goes to the start of the next (left) or previous (right) chapter; only
  /// the scroll position changes.
  void _swiped(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond;
    if (velocity.dx.abs() < 700 ||
        velocity.dx.abs() < velocity.dy.abs() * 1.5) {
      return;
    }
    final chapter = (_position.chapter + (velocity.dx < 0 ? 1 : -1)).clamp(
      0,
      widget.chapterCount - 1,
    );
    if (chapter == _position.chapter) return;
    _lastDrag = DateTime.now();
    final target = ReaderScrollPosition(chapter: chapter, offset: 0);
    widget.onPosition?.call(target);
    _jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final window = _window;
    if (window == null) return const SizedBox.shrink();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: _swiped,
      child: NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: SingleChildScrollView(
        key: const ValueKey('continuous-viewport'),
        controller: _controller,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final i in window.chapters)
              _Measured(
                key: ValueKey('continuous-chapter-$i'),
                onHeight: (h) => _measured(i, h),
                child: widget.chapterBuilder(context, i),
              ),
          ],
        ),
      ),
      ),
    );
  }

  @override
  void dispose() {
    if (widget.controller?._jump == _jumpTo) {
      widget.controller?._jump = null;
      widget.controller?._follow = null;
      widget.controller?._resume = null;
    }
    _controller.dispose();
    super.dispose();
  }
}

/// Reports the height of its child after every layout that changes it.
class _Measured extends StatefulWidget {
  const _Measured({super.key, required this.onHeight, required this.child});
  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  @override
  Widget build(BuildContext context) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final box = context.findRenderObject();
      if (mounted && box is RenderBox && box.hasSize) widget.onHeight(box.size.height);
    });
    return widget.child;
  }
}
