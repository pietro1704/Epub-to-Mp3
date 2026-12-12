part of '../settings/settings_screen.dart';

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
    final narration = settings.ttsPreferences;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Playback ──
        _SectionHeader(t.playbackSection),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('tts-narrate-quotes'),
                title: Text(t.narrateQuotationMarks),
                value: narration.punctuationNarration.quotes,
                onChanged: (value) => notifier.setTtsPreferences(
                  narration.withPunctuationNarration(quotes: value),
                ),
              ),
              SwitchListTile(
                key: const ValueKey('tts-narrate-parentheses'),
                title: Text(t.narrateParentheses),
                value: narration.punctuationNarration.parentheses,
                onChanged: (value) => notifier.setTtsPreferences(
                  narration.withPunctuationNarration(parentheses: value),
                ),
              ),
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
              SwitchListTile(
                key: const ValueKey('resume-playback-on-open'),
                secondary: Icon(
                  Icons.play_circle_outline,
                  color: cs.onSurfaceVariant,
                ),
                title: Text(t.resumePlaybackOnOpenTitle),
                subtitle: Text(
                  t.resumePlaybackOnOpenDescription,
                  style: tt.bodySmall,
                ),
                value: settings.resumePlaybackOnOpen,
                onChanged: notifier.setResumePlaybackOnOpen,
              ),
              if (rewindOptions != null)
                for (final length in RewindLength.values)
                  ListTile(
                    key: ValueKey('resume-rewind-${length.name}'),
                    title: Text(resumeRewindTitle(t, length)),
                    trailing: DropdownButton<int>(
                      value: rewindOptions.selected(
                        resumeRewindSetting(settings, length),
                        length,
                      ),
                      items: rewindOptions
                          .choices(length)
                          .map(
                            (value) => DropdownMenuItem(
                              value: value,
                              child: Text(resumeRewindLabel(t, value)),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => notifier.setResumeRewind(
                        micro: length == RewindLength.micro ? value : null,
                        short: length == RewindLength.short ? value : null,
                        long: length == RewindLength.long ? value : null,
                      ),
                    ),
                  ),
            ],
          ),
        ),
        _FooterText(t.playbackFooter),
        if (rewindOptions != null) _FooterText(t.resumeRewindFooter),
        const SizedBox(height: 20),
      ],
    );
  }
}
