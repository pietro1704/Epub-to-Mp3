import '../../design_system/menu_animation.dart';
import '../../design_system/marquee_title.dart';
import '../../design_system/player_adaptive_layout.dart';
import '../../models/playback_speeds.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';

import '../library/cover_image.dart';
import 'seek_interval_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/job_snapshot.dart';
import 'chapter_duration_estimate.dart';
import 'playback_clock.dart';
import 'audio_player_service.dart';
import '../library/library_screen.dart';
import '../../state/providers.dart';
import '../reader/reader_toc_audio_state.dart';

part 'player_chapter_list.dart';
part 'player_transport_controls.dart';
part 'player_sleep_timer.dart';
part 'player_scrubber.dart';

class FullPlayerSheet extends ConsumerStatefulWidget {
  final AudioPlayerInterface player;
  final String? bookTitle;
  final String? author;
  final String? chapterLabel;
  final Uint8List? coverArt;
  final String? bookId;

  const FullPlayerSheet({
    super.key,
    required this.player,
    this.bookTitle,
    this.author,
    this.chapterLabel,
    this.coverArt,
    this.bookId,
  });

  @override
  ConsumerState<FullPlayerSheet> createState() => _FullPlayerSheetState();
}

class _FullPlayerSheetState extends ConsumerState<FullPlayerSheet> {
  bool _downloading = false;
  String? _downloadStatus;

  Future<void> _downloadAll() async {
    if (_downloading) return;
    final chapters = widget.player.chapters;
    if (chapters.isEmpty) return;

    setState(() {
      _downloading = true;
      _downloadStatus = '0/${chapters.length}';
    });

    var completed = 0;
    for (final ch in chapters) {
      final url = ch.downloadUrl;
      // Only completed local chapter files can be saved; in-progress
      // streams and remote URLs have no local copy to keep.
      if (url == null || url.isEmpty || !url.startsWith('file:')) {
        completed++;
        if (mounted) {
          setState(() => _downloadStatus = '$completed/${chapters.length}');
        }
        continue;
      }
      try {
        final source = File.fromUri(Uri.parse(url));
        final dir = await getApplicationDocumentsDirectory();
        final folder = Directory(
          '${dir.path}/downloads/${widget.bookId ?? 'unknown'}',
        )..createSync(recursive: true);
        final target = File('${folder.path}/chapter_${ch.index}.mp3');
        if (await source.exists() && await source.length() > 0) {
          await source.copy(target.path);
        }
      } catch (error) {
        // Without a local copy the book is not marked offline below.
        debugPrint(
          'FullPlayerSheet: could not keep chapter ${ch.index}: $error',
        );
      }
      completed++;
      if (mounted) {
        setState(() => _downloadStatus = '$completed/${chapters.length}');
      }
    }

    if (!mounted) return;

    var downloadedCount = 0;
    if (widget.bookId != null) {
      final dir = await getApplicationDocumentsDirectory();
      for (final ch in chapters) {
        final file = File(
          '${dir.path}/downloads/${widget.bookId}/chapter_${ch.index}.mp3',
        );
        if (await file.exists() && await file.length() > 0) {
          downloadedCount++;
        }
      }
    }
    // Mark book as offline only after every chapter has a local copy.
    if (widget.bookId != null && downloadedCount == chapters.length) {
      final library = ref.read(libraryStoreProvider);
      final idx = library.books.indexWhere((b) => b.id == widget.bookId);
      if (idx >= 0) {
        final book = library.books[idx];
        book.cachedOffline = true;
        library.update(book);
      }
    }

    setState(() {
      _downloading = false;
      _downloadStatus = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: PlayerAdaptiveLayout(
            header: Row(
              children: [
                const SizedBox(width: 48),
                Expanded(
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(top: 8, bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.grey[400],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('fullPlayer.close'),
                  tooltip:
                      AppLocalizations.of(context)?.closePlayer ??
                      'Close player',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            artwork: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: _coverHero(context)),
                const SizedBox(height: 12),
                _titles(context),
              ],
            ),
            landscapeCover: _coverHero(context),
            landscapeTitles: _titles(context, singleLine: true),
            controls: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PlayerScrubber(player: widget.player, formatTime: _formatTime),
                const SizedBox(height: 8),
                PlayerTransportControls(player: widget.player),
                const SizedBox(height: 8),
                StreamBuilder<bool>(
                  stream: widget.player.currentIndex
                      .map((_) => widget.player.chapters.isNotEmpty)
                      .distinct(),
                  initialData: widget.player.chapters.isNotEmpty,
                  builder: (context, snapshot) => _secondaryRow(
                    context,
                    hasChapters: snapshot.data == true,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titles(BuildContext context, {bool singleLine = false}) {
    final titleStyle = Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.bold);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.bookTitle != null)
          singleLine
              ? MarqueeTitle(widget.bookTitle!, style: titleStyle)
              : Text(
                  widget.bookTitle!,
                  style: titleStyle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
        if (widget.author != null) ...[
          const SizedBox(height: 4),
          Text(
            widget.author!,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Theme.of(context).hintColor),
            maxLines: 1,
          ),
        ],
        // Real chapter name from player queue
        StreamBuilder<int?>(
          stream: widget.player.currentIndex,
          builder: (context, snap) {
            final label = _currentChapterLabel(AppLocalizations.of(context));
            if (label.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).hintColor.withValues(alpha: 0.7),
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
              ),
            );
          },
        ),
      ],
    );
  }

  void _goToNarratedPage() {
    ref.read(readerPairRequestProvider.notifier).state++;
    _openReaderAtPlayback();
  }

  /// Lowers the player and shows the reader of the book that is playing, on the chapter being
  /// narrated (the reader then turns to the sentence). It always does something: with no
  /// playing chapter the reader opens at the saved position, and the reason is logged.
  void _openReaderAtPlayback() {
    final player = widget.player;
    // A stale sheet never moves the reader to a book that is not playing: the playing book wins.
    final bookId = player.currentBookId ?? widget.bookId;
    if (bookId != null) {
      int? chapter;
      final index = player.currentIndexValue;
      final queueIndex = index == null
          ? -1
          : player.chapterIndexForPlayerIndex(index);
      if (player.currentBookId == null) {
        debugPrint(
          'Go to reading: no playing book, opening $bookId at the saved position',
        );
      } else if (queueIndex < 0 || queueIndex >= player.chapters.length) {
        debugPrint(
          'Go to reading: no playing chapter, opening $bookId at the saved position',
        );
      } else {
        chapter = player.chapters[queueIndex].index;
      }
      ref.read(readerPlaybackJumpProvider.notifier).state = (
        bookId: bookId,
        chapterIndex: chapter,
      );
      ref.read(currentlyReadingBookIdProvider.notifier).set(bookId);
      ref.read(appDestinationProvider.notifier).state = AppDestination.reader;
    } else {
      debugPrint('Go to reading: no book to open, only lowering the player');
    }
    Navigator.of(context).maybePop();
  }

  Widget _coverHero(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: t?.openReaderAtPlayback ?? 'Open reader at playback position',
      child: InkWell(
        key: const ValueKey('fullPlayer.cover'),
        borderRadius: BorderRadius.circular(20),
        onTap: _openReaderAtPlayback,
        child: _coverArt(context),
      ),
    );
  }

  Widget _coverArt(BuildContext context) {
    final t = AppLocalizations.of(context);
    if (widget.coverArt != null) {
      return Semantics(
        label: t?.albumArt ?? 'Album art',
        image: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: AspectRatio(
            aspectRatio: 2.0 / 3.0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: CoverImage(widget.coverArt!),
            ),
          ),
        ),
      );
    }
    // Decorative placeholder — hide from screen readers.
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: AspectRatio(
          aspectRatio: 2.0 / 3.0,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: Theme.of(context).colorScheme.primary
                  .withValues(alpha: 0.15),
            ),
            child: Icon(
              Icons.headphones,
              size: 80,
              // The accent itself: at half opacity over its own tint it is 2.0:1 in the dark theme.
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _secondaryRow(BuildContext context, {required bool hasChapters}) {
    final t = AppLocalizations.of(context);
    const speeds = kPlaybackSpeeds;

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        // Speed picker
        Semantics(
          label:
              '${t?.playbackSpeed ?? 'Playback speed'}: ${playbackSpeedLabel(widget.player.speed)}',
          button: true,
          child: PopupMenuButton<double>(
            popUpAnimationStyle: kMenuAnimationStyle,
            onSelected: (v) async {
              await pickPlaybackSpeed(ref, widget.player, v);
              if (mounted) setState(() {});
            },
            itemBuilder: (_) => speeds.map((s) {
              return PopupMenuItem(
                value: s,
                child: Text(
                  playbackSpeedLabel(s),
                  style: TextStyle(
                    fontWeight: widget.player.speed == s
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              );
            }).toList(),
            child: _pill(context, playbackSpeedLabel(widget.player.speed)),
          ),
        ),

        // Back to the narrated page: only while the open reader (or none) is not on the spoken
        // page. It asks the reader to follow the narration again and opens it at the playing chapter.
        if (ref.watch(readerShowsNarrationProvider) != true)
          FilledButton.tonalIcon(
            key: const ValueKey('fullPlayer.narratedPage'),
            onPressed: _goToNarratedPage,
            icon: const Icon(Icons.my_location, size: 18),
            label: Text(t?.goToNarratedPage ?? 'Go to reading'),
          ),

        // Chapter list button
        if (hasChapters)
          GestureDetector(
            onTap: () => _showChapterList(context),
            child: _pill(context, t?.tocTitle ?? 'Chapters', icon: Icons.list),
          ),

        // Download button
        if (hasChapters)
          GestureDetector(
            onTap: _downloading ? null : _downloadAll,
            child: _pill(
              context,
              _downloading
                  ? _downloadStatus ?? '...'
                  : t?.saveForOffline ?? 'Save',
              icon: _downloading ? Icons.downloading : Icons.download_rounded,
            ),
          ),

        PlayerSleepTimer(
          player: widget.player,
          pill: _pill,
          formatTime: _formatTime,
        ),
      ],
    );
  }

  void _showChapterList(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, controller) => PlayerChapterList(
          chapters: widget.player.chapters,
          player: widget.player,
        ),
      ),
    );
  }

  Widget _pill(BuildContext context, String label, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 4)],
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  /// Resolve the real chapter position and name from the player queue.
  String _currentChapterLabel(AppLocalizations? t) {
    final chapters = widget.player.chapters;
    final rawIdx = widget.player.currentIndexValue;
    if (chapters.isEmpty || rawIdx == null) return widget.chapterLabel ?? '';
    final chIdx = widget.player.chapterIndexForPlayerIndex(rawIdx);
    if (chIdx < 0 || chIdx >= chapters.length) return widget.chapterLabel ?? '';
    final title = chapters[chIdx].displayTitle;
    if (t == null) return title;
    return playerChapterPositionLabel(
      t,
      currentIndex: chIdx,
      totalChapters: chapters.length,
      chapterTitle: title,
    );
  }

  String _formatTime(double seconds) {
    if (!seconds.isFinite || seconds < 0) return '0:00';
    final total = seconds.toInt();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
