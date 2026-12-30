part of 'full_player_sheet.dart';

class PlayerSleepTimer extends StatelessWidget {
  const PlayerSleepTimer({
    super.key,
    required this.player,
    required this.pill,
    required this.formatTime,
  });

  final AudioPlayerInterface player;
  final Widget Function(BuildContext, String, {IconData? icon}) pill;
  final String Function(double) formatTime;

  @override
  Widget build(BuildContext context) => PlayerSleepPresetMenu(
    player: player,
    button: (context, remaining) => pill(
      context,
      remaining > 0
          ? formatTime(remaining)
          : (AppLocalizations.of(context)?.sleepTimer ?? 'Sleep'),
      icon: Icons.nightlight_round,
    ),
  );
}

class PlayerSleepPresetMenu extends StatelessWidget {
  const PlayerSleepPresetMenu({
    super.key,
    required this.player,
    required this.button,
  });

  final AudioPlayerInterface player;
  final Widget Function(BuildContext, double remaining) button;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final tooltip = t?.sleepTimer ?? 'Sleep timer';
    return StreamBuilder<double>(
      stream: player.sleepTimerStream,
      builder: (context, snapshot) {
        final remaining = snapshot.data ?? player.sleepTimerRemaining;
        return PopupMenuButton<int>(
          popUpAnimationStyle: kMenuAnimationStyle,
          tooltip: tooltip,
          onSelected: (minutes) =>
              player.setSleepTimer(seconds: minutes * 60.0),
          itemBuilder: (_) => [
            PopupMenuItem(value: 0, child: Text(t?.sleepTimerOff ?? 'Off')),
            for (final minutes in const [5, 15, 30, 45])
              PopupMenuItem(
                value: minutes,
                child: Text(
                  t?.sleepTimerMinutes(minutes) ?? '$minutes minutes',
                ),
              ),
            PopupMenuItem(
              value: 60,
              child: Text(t?.sleepTimerHour ?? '1 hour'),
            ),
          ],
          child: Semantics(
            label: tooltip,
            button: true,
            child: button(context, remaining),
          ),
        );
      },
    );
  }
}
