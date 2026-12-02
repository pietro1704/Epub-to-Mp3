import '../design_system/marquee_title.dart';
import '../design_system/player_adaptive_layout.dart';
import '../models/playback_speeds.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';

import 'seek_interval_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/job_snapshot.dart';
import '../services/playback/playback_clock.dart';
import '../services/playback/audio_player_service.dart';
import '../screens/library_screen.dart';
import '../state/providers.dart';
import 'reader_toc_audio_state.dart';

part 'player_chapter_list.dart';
part 'player_transport_controls.dart';
part 'player_sleep_timer.dart';

/// The remaining-time text of the scrubber (iPhone player.remaining / player.preparingAudio).
String playerRemainingLabel(
  AppLocalizations t, {
  required double durationSeconds,
  required String formatted,
}) => durationSeconds > 0 ? t.playerRemaining(formatted) : t.playerPreparingAudio;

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
                _scrubber(context),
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
            final label = _currentChapterLabel();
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

  /// Opens the reader on the chapter that is playing. Only when the player is
  /// really playing this sheet's book, so a stale sheet never moves the reader.
  void _openReaderAtPlayback() {
    final bookId = widget.bookId;
    final player = widget.player;
    final index = player.currentIndexValue;
    if (bookId == null || player.currentBookId != bookId || index == null) {
      return;
    }
    final queueIndex = player.chapterIndexForPlayerIndex(index);
    if (queueIndex < 0 || queueIndex >= player.chapters.length) return;
    ref.read(readerPlaybackJumpProvider.notifier).state = (
      bookId: bookId,
      chapterIndex: player.chapters[queueIndex].index,
    );
    ref.read(currentlyReadingBookIdProvider.notifier).set(bookId);
    ref.read(appDestinationProvider.notifier).state = AppDestination.reader;
    Navigator.of(context).maybePop();
  }

  Widget _coverHero(BuildContext context) {
    final t = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: t?.openReaderAtPlayback ?? 'Open in reader',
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
              child: Image.memory(widget.coverArt!, fit: BoxFit.cover),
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

  Widget _scrubber(BuildContext context) {
    final t = AppLocalizations.of(context);
    return StreamBuilder<Duration>(
      stream: widget.player.position,
      builder: (context, posSnap) {
        final pos = (posSnap.data?.inMilliseconds ?? 0) / 1000.0;
        final dur = widget.player.durationSeconds;
        final safeDur = dur > 0 ? dur : 1.0;
        return Column(
          children: [
            Semantics(
              label: t?.playbackPosition ?? 'Playback position',
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  activeTrackColor: Theme.of(context).colorScheme.onSurface,
                  inactiveTrackColor: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.2),
                  thumbColor: Theme.of(context).colorScheme.onSurface,
                ),
                child: Slider(
                  value: pos.clamp(0, safeDur),
                  max: safeDur,
                  onChanged: (v) => widget.player.seek(
                    Duration(milliseconds: (v * 1000).round()),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  ExcludeSemantics(
                    child: Text(
                      // Clock times are real seconds at this speed; the slider
                      // stays in audio seconds.
                      _formatTime(clockSeconds(pos, widget.player.speed)),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Builder(
                    builder: (context) {
                      final formatted = _formatTime(
                        clockSeconds(dur - pos, widget.player.speed),
                      );
                      final label = t == null
                          ? '-$formatted'
                          : playerRemainingLabel(
                              t,
                              durationSeconds: dur,
                              formatted: formatted,
                            );
                      return Semantics(
                        label: label,
                        excludeSemantics: true,
                        child: Text(
                          dur > 0 || t == null ? '-$formatted' : label,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        );
      },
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
              '${t?.playbackSpeed ?? 'Playback speed'}: ${widget.player.speed}x',
          button: true,
          child: PopupMenuButton<double>(
            onSelected: (v) async {
              await widget.player.setSpeed(v);
              if (mounted) setState(() {});
            },
            itemBuilder: (_) => speeds.map((s) {
              return PopupMenuItem(
                value: s,
                child: Text(
                  '${s}x',
                  style: TextStyle(
                    fontWeight: widget.player.speed == s
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              );
            }).toList(),
            child: _pill(context, '${widget.player.speed}x'),
          ),
        ),

        // Back to the narrated page: only while the open reader (or none) is not on the spoken
        // page. It asks the reader to follow the narration again and opens it at the playing chapter.
        if (ref.watch(readerNarrationPairedProvider) != true)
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

  /// Resolve the real chapter name from the player queue.
  String _currentChapterLabel() {
    final chapters = widget.player.chapters;
    if (chapters.isEmpty) {
      return widget.chapterLabel ?? '';
    }
    final rawIdx = widget.player.currentIndexValue;
    if (rawIdx == null) {
      return widget.chapterLabel ?? '';
    }
    final chIdx = widget.player.chapterIndexForPlayerIndex(rawIdx);
    if (chIdx < chapters.length) {
      return chapters[chIdx].displayTitle;
    }
    return widget.chapterLabel ?? '';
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
