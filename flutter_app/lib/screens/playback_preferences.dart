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
    final rewindOptions = ref.watch(resumeRewindOptionsProvider);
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
              if (rewindOptions != null)
                for (final long in [false, true])
                  ListTile(
                    key: ValueKey(
                      long ? 'resume-rewind-long' : 'resume-rewind-short',
                    ),
                    title: Text(
                      long ? t.resumeRewindLong : t.resumeRewindShort,
                    ),
                    trailing: DropdownButton<int>(
                      value: rewindOptions.selected(
                        long
                            ? settings.resumeRewindLongSeconds
                            : settings.resumeRewindShortSeconds,
                        long: long,
                      ),
                      items: rewindOptions.options
                          .map(
                            (value) => DropdownMenuItem(
                              value: value,
                              child: Text(
                                value == 0 ? t.resumeRewindOff : '$value s',
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => notifier.setResumeRewind(
                        short: long ? null : value,
                        long: long ? value : null,
                      ),
                    ),
                  ),
            ],
          ),
        ),
        _FooterText(
          rewindOptions == null
              ? t.playbackFooter
              : '${t.playbackFooter}\n\n${t.resumeRewindFooter}',
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}
