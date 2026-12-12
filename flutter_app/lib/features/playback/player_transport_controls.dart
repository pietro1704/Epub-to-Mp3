part of 'full_player_sheet.dart';

class PlayerTransportControls extends StatelessWidget {
  const PlayerTransportControls({super.key, required this.player});
  final AudioPlayerInterface player;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return StreamBuilder<PlaybackPhase>(
      stream: player.phases,
      initialData: player.phase,
      builder: (context, snap) {
        final isPlaying =
            snap.data == PlaybackPhase.playing ||
            snap.data == PlaybackPhase.loading ||
            snap.data == PlaybackPhase.buffering;
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Previous chapter
              Semantics(
                label: t?.playerPreviousChapter ?? 'Previous chapter',
                button: true,
                child: IconButton(
                  icon: const Icon(Icons.skip_previous_rounded),
                  iconSize: 32,
                  onPressed: player.previousChapter,
                  tooltip: t?.playerPreviousChapter ?? 'Previous chapter',
                ),
              ),
              const SizedBox(width: 12),
              // Skip -15s
              Semantics(
                label:
                    '${t?.seekBackwardInterval ?? 'Skip backward'} ${player.seekBackwardSeconds} s',
                button: true,
                child: IconButton(
                  icon: SeekIntervalIcon(
                    key: ValueKey('seek.backward.15'),
                    forward: false,
                    seconds: player.seekBackwardSeconds,
                    size: 32,
                  ),
                  iconSize: 32,
                  onPressed: () => player.skipBackward(),
                  tooltip:
                      '${t?.seekBackwardInterval ?? 'Skip backward'} ${player.seekBackwardSeconds} s',
                ),
              ),
              const SizedBox(width: 12),
              // Play/pause
              Semantics(
                label: isPlaying ? (t?.pause ?? 'Pause') : (t?.play ?? 'Play'),
                button: true,
                child: IconButton(
                  icon: Icon(
                    isPlaying
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                  ),
                  iconSize: 72,
                  onPressed: player.togglePlayPause,
                ),
              ),
              const SizedBox(width: 12),
              // Skip +15s
              Semantics(
                label:
                    '${t?.seekForwardInterval ?? 'Skip forward'} ${player.seekForwardSeconds} s',
                button: true,
                child: IconButton(
                  icon: SeekIntervalIcon(
                    key: ValueKey('seek.forward.15'),
                    forward: true,
                    seconds: player.seekForwardSeconds,
                    size: 32,
                  ),
                  iconSize: 32,
                  onPressed: () => player.skipForward(),
                  tooltip:
                      '${t?.seekForwardInterval ?? 'Skip forward'} ${player.seekForwardSeconds} s',
                ),
              ),
              const SizedBox(width: 12),
              // Next chapter
              Semantics(
                label: t?.playerNextChapter ?? 'Next chapter',
                button: true,
                child: IconButton(
                  icon: const Icon(Icons.skip_next_rounded),
                  iconSize: 32,
                  onPressed: player.nextChapter,
                  tooltip: t?.playerNextChapter ?? 'Next chapter',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
