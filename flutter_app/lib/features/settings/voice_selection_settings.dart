part of 'settings_screen.dart';

/// The first group of the Models root, in the iPhone order (ModelsScreenController.swift:96): the
/// installed system voice fallback, online (Edge) speech, footnote narration, quotes, parentheses, silence trim, then
/// [trailing]. Which voice
/// plays each language is chosen per language, on the language's page; the global primary and
/// reserve menus no longer exist (`migrateGlobalVoiceToLanguageChoices` moved what they held).
class VoiceSelectionSettings extends ConsumerWidget {
  const VoiceSelectionSettings({super.key, this.trailing = const []});

  /// Rows that close the group, such as All languages.
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final catalog = ref.watch(ttsCatalogProvider).asData?.value;
    final recommended =
        catalog?.recommendedPreferences ?? const TtsPreferences.appDefaults();
    final preferences = settings.configuredTtsPreferences ?? recommended;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('tts-automatic-system-fallback'),
                title: Text(t.ttsAutomaticSystemFallback),
                subtitle: Text(t.ttsAutomaticSystemFallbackDescription),
                value: preferences.allowAutomaticSystemFallback,
                onChanged: (value) => notifier.setTtsPreferences(
                  preferences.withAutomaticSystemFallback(value),
                ),
              ),
              SwitchListTile(
                key: const ValueKey('tts-online-fallback'),
                title: Text(t.ttsAllowOnlineSecondary),
                subtitle: Text(t.ttsOnlineSecondaryDescription),
                value: preferences.allowOnlineFallback,
                onChanged: (value) {
                  // Edge as the primary voice needs this consent: revoking it
                  // moves the primary to the default Piper at once.
                  final prefs = !value && preferences.primary.engine == 'edge'
                      ? preferences.withPrimary(TtsSelection.automaticPiper)
                      : preferences;
                  notifier.setTtsPreferences(
                    TtsPreferences(
                      primary: prefs.primary,
                      secondary: !value && prefs.secondary?.engine == 'edge'
                          ? null
                          : prefs.secondary,
                      allowOnlineFallback: value,
                      policyVersion: prefs.policyVersion,
                      footnoteNarration: prefs.footnoteNarration,
                      silenceTrim: prefs.silenceTrim,
                      punctuationNarration: prefs.punctuationNarration,
                    ),
                  );
                },
              ),
              // Footnotes are read inline by default (shared Rust narration); the 16e keeps this
              // row under Models.
              SwitchListTile(
                key: const ValueKey('tts-footnote-narration'),
                title: Text(t.ttsFootnoteNarration),
                subtitle: Text(t.ttsFootnoteNarrationDescription),
                value:
                    preferences.footnoteNarration == FootnoteNarration.inline,
                onChanged: (value) => notifier.setTtsPreferences(
                  preferences.withFootnoteNarration(
                    value ? FootnoteNarration.inline : FootnoteNarration.skip,
                  ),
                ),
              ),
              // Quotes and parentheses follow footnotes, as in the 16e
              // (ModelsScreenController.swift NarrationRow.quotes/.parentheses).
              SwitchListTile(
                key: const ValueKey('tts-narrate-quotes'),
                title: Text(t.narrateQuotationMarks),
                subtitle: Text(t.narrateQuotationMarksDescription),
                value: preferences.punctuationNarration.quotes,
                onChanged: (value) => notifier.setTtsPreferences(
                  preferences.withPunctuationNarration(quotes: value),
                ),
              ),
              SwitchListTile(
                key: const ValueKey('tts-narrate-parentheses'),
                title: Text(t.narrateParentheses),
                subtitle: Text(t.narrateParenthesesDescription),
                value: preferences.punctuationNarration.parentheses,
                onChanged: (value) => notifier.setTtsPreferences(
                  preferences.withPunctuationNarration(parentheses: value),
                ),
              ),
              // The default level for new audio; the 16e keeps it after footnotes
              // (ModelsScreenController.swift NarrationRow.silenceTrim).
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: SilenceTrimField(
                  key: const ValueKey('tts-silence-trim'),
                  value: preferences.silenceTrim,
                  onChanged: (level) => notifier.setTtsPreferences(
                    preferences.withSilenceTrim(level),
                  ),
                ),
              ),
              ...trailing,
            ],
          ),
        ),
      ],
    );
  }
}
