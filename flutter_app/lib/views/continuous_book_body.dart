import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../features/reader/continuous_reader_surface.dart';
import '../features/reader/embedded_reader_probe.dart';
import '../features/reader/rich_reader_surface.dart';
import '../models/app_settings.dart';
import '../models/ebook_fulltext.dart';
import '../services/reader/reader_scroll_planner.dart';

/// The "Scrolling" layout: the whole book as one scroll, as on iOS. The shared planner picks
/// the mounted chapters; each is an embedded rich surface. Where the planner is unavailable
/// (no shared library), [fallback] — the per-chapter reader — is shown instead.
class ContinuousBookBody extends StatefulWidget {
  const ContinuousBookBody({
    super.key,
    required this.fulltext,
    required this.initialChapter,
    required this.initialScalar,
    required this.settings,
    required this.background,
    required this.foreground,
    required this.bodyStyle,
    required this.headingStyle,
    required this.fallback,
    this.planner,
    this.maxColumnWidth,
    this.onPosition,
    this.onCenterTap,
    this.onAutoHideChrome,
    this.onLinkTap,
  });

  final EbookFulltext fulltext;
  final int initialChapter;

  /// Scalar text offset to open at inside [initialChapter].
  final int initialScalar;
  final MirrorAppSettings settings;
  final Color background, foreground;
  final TextStyle bodyStyle, headingStyle;
  final Widget fallback;
  final ReaderScrollPlanner? planner;
  final double? maxColumnWidth;

  /// The chapter and scalar text offset under the top edge.
  final void Function(int chapter, int? scalar)? onPosition;
  final VoidCallback? onCenterTap, onAutoHideChrome;
  final ValueChanged<String?>? onLinkTap;

  @override
  State<ContinuousBookBody> createState() => _ContinuousBookBodyState();
}

class _ContinuousBookBodyState extends State<ContinuousBookBody> {
  late final ReaderScrollPlanner _planner = widget.planner ?? ReaderScrollPlanner.instance;
  final _controller = ContinuousReaderController();
  final _probes = <int, EmbeddedReaderProbe>{};
  bool? _available;

  int get _count => widget.fulltext.chapters.length;

  @override
  void initState() {
    super.initState();
    _planner
        .planWindow(
          chapterCount: _count,
          position: const ReaderScrollPosition(chapter: 0, offset: 0),
          heights: List.filled(_count, null),
          estimate: 1200,
          viewport: 600,
        )
        .then((window) {
          if (!mounted) return;
          setState(() => _available = window != null);
          if (window != null) _restore(0);
        });
  }

  /// Moves to the saved text offset once its chapter has been measured.
  void _restore(int attempt) {
    if (widget.initialScalar <= 0 || attempt > 60) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final y = _probes[widget.initialChapter]?.yOf(widget.initialScalar);
      if (y == null) return _restore(attempt + 1);
      _controller.jumpTo(ReaderScrollPosition(chapter: widget.initialChapter, offset: y));
    });
  }

  Widget _chapter(BuildContext context, int index) {
    final chapter = widget.fulltext.chapters[index];
    if (chapter.html?.trim().isNotEmpty != true) {
      return Padding(
        padding: EdgeInsets.all(widget.settings.readerMargin),
        child: Text(chapter.text, style: widget.bodyStyle),
      );
    }
    return RichReaderSurface(
      embedded: true,
      probe: _probes.putIfAbsent(index, EmbeddedReaderProbe.new),
      chapter: chapter,
      maxColumnWidth: widget.maxColumnWidth,
      settings: widget.settings,
      background: widget.background,
      foreground: widget.foreground,
      bodyStyle: widget.bodyStyle,
      headingStyle: widget.headingStyle,
      onCenterTap: widget.onCenterTap,
      onAutoHideChrome: widget.onAutoHideChrome,
      onLinkTap: widget.onLinkTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final available = _available;
    if (available == null) return const SizedBox.shrink();
    if (!available) return widget.fallback;
    return ColoredBox(
      color: widget.background,
      child: ContinuousReaderSurface(
        chapterCount: _count,
        initial: ReaderScrollPosition(chapter: widget.initialChapter, offset: 0),
        controller: _controller,
        planner: _planner,
        chapterBuilder: _chapter,
        onPosition: (position) => widget.onPosition?.call(
          position.chapter,
          _probes[position.chapter]?.scalarAt(position.offset),
        ),
      ),
    );
  }
}
