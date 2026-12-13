import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'quotes and parentheses are on by default and only an off is serialized',
    () {
      const defaults = TtsPreferences();
      expect(defaults.punctuationNarration.quotes, isTrue);
      expect(defaults.punctuationNarration.parentheses, isTrue);
      expect(defaults.toJson().containsKey('punctuation_narration'), isFalse);
      final off = defaults.withPunctuationNarration(quotes: false);
      expect(off.toJson()['punctuation_narration'], {
        'quotes': false,
        'parentheses': true,
      });
      final back = TtsPreferences.fromJson(off.toJson());
      expect(back.punctuationNarration.quotes, isFalse);
      expect(back.punctuationNarration.parentheses, isTrue);
      expect(
        off.withPrimary(TtsSelection.system).punctuationNarration.quotes,
        isFalse,
      );
    },
  );

  testWidgets(
    'the Models switches default on, sit after footnotes and before silence trim like the 16e, and persist each choice',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(child: VoiceSelectionSettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final quotes = find.byKey(const ValueKey('tts-narrate-quotes'));
      final parens = find.byKey(const ValueKey('tts-narrate-parentheses'));
      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(
        top('tts-footnote-narration'),
        lessThan(top('tts-narrate-quotes')),
      );
      expect(
        top('tts-narrate-quotes'),
        lessThan(top('tts-narrate-parentheses')),
      );
      expect(top('tts-narrate-parentheses'), lessThan(top('tts-silence-trim')));
      expect(tester.widget<SwitchListTile>(quotes).value, isTrue);
      expect(tester.widget<SwitchListTile>(parens).value, isTrue);
      await tester.tap(quotes);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(quotes).value, isFalse);
      expect(tester.widget<SwitchListTile>(parens).value, isTrue);
      final container = ProviderScope.containerOf(tester.element(quotes));
      expect(
        container
            .read(settingsProvider)
            .ttsPreferences
            .punctuationNarration
            .quotes,
        isFalse,
      );
    },
  );

  testWidgets('the Playback section no longer carries the switches', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(child: PlaybackPreferences()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tts-narrate-quotes')), findsNothing);
    expect(find.byKey(const ValueKey('tts-narrate-parentheses')), findsNothing);
  });
}
