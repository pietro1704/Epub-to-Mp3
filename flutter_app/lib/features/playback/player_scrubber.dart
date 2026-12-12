part of 'full_player_sheet.dart';

/// Remaining-time announcement of the scrubber (iPhone player.remaining / estimatedRemaining / preparingAudio).
String playerRemainingLabel(
  AppLocalizations t, {
  required double durationSeconds,
  required String formatted,
  bool estimated = false,
}) {
  if (durationSeconds <= 0) return t.playerPreparingAudio;
  return estimated
      ? t.playerEstimatedRemaining(formatted)
      : t.playerRemaining(formatted);
}

/// Chapter-of-N subtitle of the expanded player (iPhone player.chapterOf).
String playerChapterPositionLabel(
  AppLocalizations t, {
  required int currentIndex,
  required int totalChapters,
  String? chapterTitle,
}) {
  if (totalChapters <= 0) return chapterTitle ?? '';
  final position = t.playerChapterOf(currentIndex + 1, totalChapters);
  final title = chapterTitle?.trim() ?? '';
  if (title.isEmpty || title == position) return position;
  return '$position · $title';
}

typedef _SeekTarget = ({
  AudioPlayerInterface player,
  String? book,
  int? chapter,
});

class _PlayerScrubber extends StatefulWidget {
  const _PlayerScrubber({required this.player, required this.formatTime});

  final AudioPlayerInterface player;
  final String Function(double) formatTime;

  @override
  State<_PlayerScrubber> createState() => _PlayerScrubberState();
}

class _PlayerScrubberState extends State<_PlayerScrubber> {
  _SeekTarget? _dragTarget;
  double? _preview;

  ChapterProgress? get _currentChapter {
    final player = widget.player;
    final index = player.currentIndexValue;
    final queueIndex = index == null
        ? -1
        : player.chapterIndexForPlayerIndex(index);
    final chapters = player.chapters;
    return queueIndex >= 0 && queueIndex < chapters.length
        ? chapters[queueIndex]
        : null;
  }

  _SeekTarget get _currentTarget => (
    player: widget.player,
    book: widget.player.currentBookId,
    chapter: _currentChapter?.index,
  );

  void _showPreview(double position) {
    if (_dragTarget == null) return;
    setState(() => _preview = position);
  }

  void _cancel() {
    _dragTarget = null;
    if (_preview != null) setState(() => _preview = null);
  }

  double get _duration =>
      effectiveChapterDurationSeconds(widget.player, _currentChapter);

  void _commit(double position) {
    final target = _dragTarget;
    _cancel();
    if (target != _currentTarget || _duration == 0) return;
    unawaited(
      widget.player.seek(Duration(milliseconds: (position * 1000).round())),
    );
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration?>(
    stream: widget.player.durationChanges,
    builder: (context, _) => _buildPosition(context),
  );

  Widget _buildPosition(BuildContext context) {
    final t = AppLocalizations.of(context);
    return StreamBuilder<Duration>(
      stream: widget.player.position,
      builder: (context, posSnap) {
        final playbackPosition = (posSnap.data?.inMilliseconds ?? 0) / 1000.0;
        final dur = _duration;
        final pos = dur > 0 ? _preview ?? playbackPosition : playbackPosition;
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
                child: Listener(
                  onPointerCancel: (_) => _cancel(),
                  child: Slider(
                    value: pos.clamp(0, safeDur),
                    max: safeDur,
                    onChangeStart: (value) {
                      _dragTarget = _currentTarget;
                      _showPreview(value);
                    },
                    onChanged: dur > 0 ? _showPreview : null,
                    onChangeEnd: _commit,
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
                      widget.formatTime(clockSeconds(pos, widget.player.speed)),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Builder(
                    builder: (context) {
                      final formatted = widget.formatTime(
                        clockSeconds(dur - pos, widget.player.speed),
                      );
                      final estimated = isEffectiveChapterDurationEstimated(
                        widget.player,
                        _currentChapter,
                      );
                      final label = t == null
                          ? '−$formatted'
                          : playerRemainingLabel(
                              t,
                              durationSeconds: dur,
                              formatted: formatted,
                              estimated: estimated,
                            );
                      final visible = dur > 0 || t == null
                          ? '${estimated ? '≈ ' : ''}−$formatted'
                          : label;
                      return Semantics(
                        label: label,
                        excludeSemantics: true,
                        child: Text(
                          visible,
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
}
