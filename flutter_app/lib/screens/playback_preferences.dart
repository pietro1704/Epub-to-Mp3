part of 'settings_screen.dart';

class PlaybackPreferences extends ConsumerWidget {
  const PlaybackPreferences({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Playback ──
        _SectionHeader(t.playbackSection),
        Card(
          child: Column(
            children: [
              for (final forward in [false, true])
                ListTile(
                  title: Text(
                    forward ? t.seekForwardInterval : t.seekBackwardInterval,
                  ),
                  trailing: DropdownButton<int>(
                    value: forward
                        ? settings.seekForwardSeconds
                        : settings.seekBackwardSeconds,
                    items: PlaybackSettings.seekIntervals
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text('$value s'),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => notifier.setSeekIntervals(
                      forward: forward ? value : null,
                      backward: forward ? null : value,
                    ),
                  ),
                ),
              ListTile(
                key: const ValueKey('remote-button-mode'),
                leading: Icon(
                  Icons.settings_remote_outlined,
                  color: cs.onSurfaceVariant,
                ),
                title: Text(t.remoteButtonModeTitle),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    t.remoteButtonModeDescription,
                    style: tt.bodySmall,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
                child: SegmentedButton<RemoteButtonMode>(
                  key: const ValueKey('remote-button-mode-choice'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: RemoteButtonMode.chapter,
                      label: Text(t.remoteButtonModeChapter),
                    ),
                    ButtonSegment(
                      value: RemoteButtonMode.seconds,
                      label: Text(t.remoteButtonModeSeconds),
                    ),
                  ],
                  selected: {settings.remoteButtonMode},
                  onSelectionChanged: (mode) =>
                      notifier.setRemoteButtonMode(mode.first),
                ),
              ),
            ],
          ),
        ),
        _FooterText(t.playbackFooter),
        const SizedBox(height: 20),
      ],
    );
  }
}
