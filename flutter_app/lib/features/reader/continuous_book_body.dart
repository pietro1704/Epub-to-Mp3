import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'continuous_reader_surface.dart';
import 'scalar_utf16_index.dart';
import 'embedded_reader_probe.dart';
import 'reader_chapter_content.dart';
import 'rich_reader_surface.dart';
import '../../models/app_settings.dart';
import '../../models/ebook_fulltext.dart';
import 'reader_scroll_planner.dart';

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
    this.onPlayFromHere,
    this.onAutoHideChrome,
    this.onLinkTap,
    this.narrationChapter,
    this.narrationRange,
    this.followNarration = false,
    this.pairRequest = 0,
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

  /// "Play from here" on selected text: the chapter and the UTF-16 offset in its text.
  final void Function(int chapter, int utf16)? onPlayFromHere;

  /// The chapter being narrated and the spoken UTF-16 range in it; painted, and followed
  /// when [followNarration] is on.
  final int? narrationChapter;
  final TextRange? narrationRange;
  final bool followNarration;

  /// Bumped to go back to the narrated line after reading elsewhere.
  final int pairRequest;

  @override
  State<ContinuousBookBody> createState() => _ContinuousBookBodyState();
}

class _ContinuousBookBodyState extends State<ContinuousBookBody> {
  late final ReaderScrollPlanner _planner =
      widget.planner ?? ReaderScrollPlanner.instance;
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

  @override
  void didUpdateWidget(covariant ContinuousBookBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pairRequest != widget.pairRequest) {
      _controller.resumeFollowing();
      _followNarration(force: true);
    } else if (oldWidget.narrationRange != widget.narrationRange ||
        oldWidget.narrationChapter != widget.narrationChapter) {
      _followNarration();
    }
  }

  void _followNarration({bool force = false}) {
    final chapter = widget.narrationChapter;
    final range = widget.narrationRange;
    if (_available != true || chapter == null || range == null) return;
    if (!force && !widget.followNarration) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final text = widget.fulltext.chapters[chapter].text;
      final scalar = ScalarUtf16Index.of(text)
          .scalar(range.start.clamp(0, text.length));
      // A chapter that is not mounted has no probe: the line is placed at its start.
      final y = _probes[chapter]?.yOf(scalar) ?? 0;
      _controller.follow(ReaderScrollPosition(chapter: chapter, offset: y));
    });
  }

  /// Moves to the saved text offset once its chapter has been measured.
  void _restore(int attempt) {
    if (widget.initialScalar <= 0 || attempt > 60) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final y = _probes[widget.initialChapter]?.yOf(widget.initialScalar);
      if (y == null) return _restore(attempt + 1);
      _controller.jumpTo(
        ReaderScrollPosition(chapter: widget.initialChapter, offset: y),
      );
    });
  }

  Widget _chapter(BuildContext context, int index) {
    final chapter = widget.fulltext.chapters[index];
    final play = widget.onPlayFromHere;
    final onPlayFromHere = play == null
        ? null
        : (int utf16) => play(index, utf16);
    if (chapter.html?.trim().isNotEmpty != true) {
      return Padding(
        padding: EdgeInsets.all(widget.settings.readerMargin),
        child: ReaderSentenceText(
          span: SentenceSpan(
            id: 'chapter',
            text: chapter.text,
            startChar: 0,
            endChar: chapter.text.runes.length,
          ),
          source: chapter.text,
          style: widget.bodyStyle,
          textAlign: TextAlign.start,
          onPlayFromHere: onPlayFromHere,
        ),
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
      onPlayFromHere: onPlayFromHere,
      highlight: index == widget.narrationChapter
          ? widget.narrationRange
          : null,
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
        initial: ReaderScrollPosition(
          chapter: widget.initialChapter,
          offset: 0,
        ),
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
