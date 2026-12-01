// Persistent mini player bar shown at the bottom of all tabs, above the
// NavigationBar. Mirrors iOS MiniPlayerBar.
//
// Layout: [cover 44x44] [chapter / book] [spacer] [play/pause] [skip +15s].
// Tap opens FullPlayerSheet. Hidden when nothing is playing.

import '../design_system/player_adaptive_layout.dart';
import '../services/conversion/pdf_ocr_preparer.dart';
import '../services/cover_decoder.dart';
import '../models/playback_speeds.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'seek_interval_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/playback/audio_player_service.dart';
import '../l10n/app_localizations.dart';
import '../services/playback/playback_snapshot.dart';

import '../services/playback/background_audio_handler.dart' as background_audio;
import '../state/providers.dart';
import 'full_player_sheet.dart';
import '../screens/library_screen.dart';

class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinator = ref.watch(playbackCoordinatorProvider);
    return StreamBuilder<PlaybackSnapshot>(
      stream: coordinator.stream,
      initialData: coordinator.snapshot,
      builder: (context, snapshot) => _buildWithSnapshot(
        context,
        ref,
        coordinator,
        snapshot.data ?? coordinator.snapshot,
      ),
    );
  }

  Widget _buildWithSnapshot(
    BuildContext context,
    WidgetRef ref,
    PlaybackCoordinator coordinator,
    PlaybackSnapshot playback,
  ) {
    final t = AppLocalizations.of(context);
    final player = ref.watch(globalAudioPlayerProvider);
    final readerBook = ref.watch(currentlyReadingBookIdProvider);
    final playingBookId =
        ref.watch(appDestinationProvider) == AppDestination.reader
        ? readerBook
        : player.currentBookId ?? ref.watch(currentlyPlayingBookIdProvider);
    if (playingBookId == null) return const SizedBox.shrink();

    final library = ref.watch(libraryStoreProvider);
    final book = library.books.cast().firstWhere(
      (b) => b.id == playingBookId,
      orElse: () => null,
    );
    if (book == null) return const SizedBox.shrink();

    final backgroundHandler = ref.watch(backgroundAudioHandlerProvider);
    final cs = Theme.of(context).colorScheme;
    final Uint8List? coverArt = _decodeCover(book.coverBase64);

    final differentBook =
        player.currentBookId != null && player.currentBookId != playingBookId;
    if (differentBook) playback = const PlaybackSnapshot.initial();
    return GestureDetector(
      onTap: differentBook
          ? null
          : () => _showFullPlayer(
              context,
              player,
              book.resolvedTitle,
              book.author,
              coverArt,
              playingBookId,
            ),
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          border: Border(top: BorderSide(color: cs.outlineVariant, width: 0.5)),
        ),
        child: _SystemBarInset(
          keepWhenHidden:
              ref.watch(appDestinationProvider) == AppDestination.reader,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                // Cover art 44x44 — decorative, excluded from semantics
                ExcludeSemantics(
                  child: coverArt != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(
                            coverArt,
                            width: 44,
                            height: 44,
                            fit: BoxFit.contain,
                          ),
                        )
                      : Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            color: cs.primaryContainer,
                          ),
                          child: Icon(
                            Icons.headphones,
                            color: cs.onPrimaryContainer,
                            size: 22,
                          ),
                        ),
                ),
                const SizedBox(width: 10),

                // The audible chapter is primary; the book is secondary.
                Expanded(
                  child: StreamBuilder<int?>(
                    stream: player.currentIndex,
                    initialData: player.currentIndexValue,
                    builder: (context, snapshot) {
                      final playerIndex = differentBook ? null : snapshot.data;
                      final chapterIndex = playerIndex == null
                          ? null
                          : player.chapterIndexForPlayerIndex(playerIndex);
                      final chapter =
                          chapterIndex != null &&
                              chapterIndex >= 0 &&
                              chapterIndex < player.chapters.length
                          ? player.chapters[chapterIndex]
                          : null;
                      final chapterTitle =
                          chapter?.displayTitle ?? book.resolvedTitle;
                      if (backgroundHandler != null && !differentBook) {
                        unawaited(
                          backgroundHandler.setMetadata(
                            background_audio.BackgroundAudioMetadata(
                              bookId: book.id,
                              bookTitle: book.resolvedTitle,
                              author: book.author,
                              chapterTitle: chapter?.displayTitle,
                              chapterIndex: chapter?.index,
                            ),
                          ),
                        );
                      }
                      return Semantics(
                        label: '$chapterTitle, ${book.resolvedTitle}',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              chapterTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            ValueListenableBuilder<({int page, int total})?>(
                              valueListenable: pdfOcrProgress,
                              builder: (context, ocr, _) => Text(
                                ocr != null && t != null
                                    ? t.ocrRecognizingPage(ocr.page, ocr.total)
                                    : book.resolvedTitle,
                                key: ocr != null && t != null
                                    ? const ValueKey('ocr-progress')
                                    : null,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

                // Skip -15s
                IconButton(
                  icon: SeekIntervalIcon(
                    key: ValueKey('seek.backward.15'),
                    forward: false,
                    seconds: player.seekBackwardSeconds,
                  ),
                  onPressed: () => player.skipBackward(),
                  tooltip:
                      '${t?.seekBackwardInterval ?? 'Skip backward'} ${player.seekBackwardSeconds} s',
                ),

                // Play/pause or loading state. The coordinator snapshot is the
                // only state used to render this control.
                if (playback.isLoading)
                  IconButton(
                    tooltip: t?.pause ?? 'Pause',
                    onPressed: player.hasQueuedAudio
                        ? () => player.pause()
                        : null,
                    icon: const Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        Icon(Icons.pause_rounded, size: 18),
                      ],
                    ),
                  )
                else
                  Semantics(
                    label: playback.isPlaying
                        ? (t?.pause ?? 'Pause')
                        : (t?.play ?? 'Play'),
                    button: true,
                    child: IconButton(
                      icon: Icon(
                        playback.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 28,
                      ),
                      onPressed: () async {
                        if (differentBook) {
                          if (!await coordinator.selectBook(playingBookId)) {
                            return;
                          }
                        }
                        if (player.chapters.isEmpty) {
                          coordinator.beginInitialAudioRequest();
                          try {
                            await ref.read(playbackRequestProvider)?.call();
                          } finally {
                            coordinator.finishInitialAudioRequest();
                          }
                          return;
                        }
                        player.togglePlayPause();
                      },
                    ),
                  ),

                // Skip +15s
                IconButton(
                  icon: SeekIntervalIcon(
                    key: ValueKey('seek.forward.15'),
                    forward: true,
                    seconds: player.seekForwardSeconds,
                  ),
                  onPressed: () => player.skipForward(),
                  tooltip:
                      '${t?.seekForwardInterval ?? 'Skip forward'} ${player.seekForwardSeconds} s',
                ),

                if (ref.watch(readerNarrationPairedProvider) == false ||
                    ref.watch(readerLeftPlayingChapterProvider))
                  IconButton(
                    key: const ValueKey('miniPlayer.resumeFollow'),
                    tooltip: t?.backToFollowing ?? 'Back to following',
                    onPressed: () =>
                        ref.read(readerPairRequestProvider.notifier).state++,
                    icon: const Icon(Icons.replay_rounded),
                  ),

                // Speed picker — compact label
                PopupMenuButton<double>(
                  onSelected: (v) => player.setSpeed(v),
                  tooltip: 'Playback speed',
                  padding: EdgeInsets.zero,
                  itemBuilder: (_) => kPlaybackSpeeds
                      .map(
                        (s) => PopupMenuItem(
                          value: s,
                          child: Text(
                            '${s}x',
                            style: TextStyle(
                              fontWeight: player.speed == s
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  child: Semantics(
                    label: 'Speed ${player.speed}x',
                    button: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '${player.speed}x',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),

                // Sleep timer — tap cycles presets
                StreamBuilder<double>(
                  stream: player.sleepTimerStream,
                  builder: (context, snap) {
                    final remaining = snap.data ?? player.sleepTimerRemaining;
                    return Semantics(
                      label: remaining > 0
                          ? 'Sleep timer active'
                          : 'Sleep timer off',
                      button: true,
                      child: IconButton(
                        icon: Icon(
                          remaining > 0
                              ? Icons.nightlight
                              : Icons.nightlight_outlined,
                          size: 20,
                        ),
                        onPressed: () {
                          const presets = [0.0, 900.0, 1800.0, 2700.0, 3600.0];
                          final current = player.sleepTimerRemaining;
                          final next =
                              presets.where((p) => p > current).firstOrNull ??
                              0.0;
                          player.setSleepTimer(seconds: next);
                        },
                        tooltip: 'Sleep timer',
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showFullPlayer(
    BuildContext context,
    AudioPlayerInterface player,
    String? bookTitle,
    String? author,
    Uint8List? coverArt,
    String? bookId,
  ) {
    final size = MediaQuery.sizeOf(context);
    final phoneLandscape = PlayerAdaptiveLayout.isPhoneLandscape(size);
    if (size.width >= 720 && !phoneLandscape) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: SizedBox(
            width: size.width * .9,
            height: size.height * .85,
            child: FullPlayerSheet(
              player: player,
              bookTitle: bookTitle,
              author: author,
              coverArt: coverArt,
              bookId: bookId,
            ),
          ),
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // The default sheet width would squeeze the two landscape columns.
      constraints: phoneLandscape ? BoxConstraints(maxWidth: size.width) : null,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, controller) {
          return FullPlayerSheet(
            player: player,
            bookTitle: bookTitle,
            author: author,
            coverArt: coverArt,
            bookId: bookId,
          );
        },
      ),
    );
  }

  static Uint8List? _decodeCover(String? base64Str) =>
      CoverDecoder.decode(base64Str);
}

/// Keeps the bar's content above the system navigation bar. In the reader the
/// largest inset seen stays reserved, so the page does not move when the reader
/// chrome hides the system bars.
class _SystemBarInset extends StatefulWidget {
  const _SystemBarInset({required this.keepWhenHidden, required this.child});

  final bool keepWhenHidden;
  final Widget child;

  @override
  State<_SystemBarInset> createState() => _SystemBarInsetState();
}

class _SystemBarInsetState extends State<_SystemBarInset> {
  double _largest = 0;
  Orientation? _orientation;

  @override
  Widget build(BuildContext context) {
    final current = MediaQuery.paddingOf(context).bottom;
    final orientation = MediaQuery.orientationOf(context);
    if (!widget.keepWhenHidden || orientation != _orientation) _largest = 0;
    _orientation = orientation;
    if (current > _largest) _largest = current;
    return Padding(
      padding: EdgeInsets.only(
        bottom: widget.keepWhenHidden ? _largest : current,
      ),
      child: widget.child,
    );
  }
}
