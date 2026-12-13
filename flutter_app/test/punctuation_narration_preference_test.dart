import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/tts_catalog.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/features/reader/reader_narration_menu.dart';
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

  test('dashes and colons are off by default and serialized only when on', () {
    const defaults = TtsPreferences();
    expect(defaults.punctuationNarration.dashes, isFalse);
    expect(defaults.punctuationNarration.colons, isFalse);
    final on = defaults.withPunctuationNarration(dashes: true, colons: true);
    expect(on.toJson()['punctuation_narration'], {
      'quotes': true,
      'parentheses': true,
      'dashes': true,
      'colons': true,
    });
    final back = TtsPreferences.fromJson(on.toJson());
    expect(back.punctuationNarration.dashes, isTrue);
    expect(back.punctuationNarration.colons, isTrue);
  });

  testWidgets('Settings and Models no longer carry the punctuation switches', (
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
            body: SingleChildScrollView(child: VoiceSelectionSettings()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tts-narrate-quotes')), findsNothing);
    expect(find.byKey(const ValueKey('tts-narrate-parentheses')), findsNothing);
  });

  testWidgets(
    'the reading-book menu toggles each punctuation option for that book only',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          ttsCatalogProvider.overrideWith(
            (ref) => Future<TtsCatalog>.error(StateError('no catalog')),
          ),
          installedNarrationModelIdsProvider.overrideWith(
            (ref) async => const {'pt_BR-faber-medium'},
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              appBar: AppBar(
                actions: const [ReaderNarrationMenu(bookId: 'book-a')],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      Future<void> open() async {
        await tester.tap(find.byKey(const ValueKey('reader-overflow-menu')));
        await tester.pumpAndSettle();
      }

      bool checked(String key) => tester
          .widget<CheckedPopupMenuItem<Object>>(find.byKey(ValueKey(key)))
          .checked;

      await open();
      expect(checked('reader-punctuation-quotes'), isTrue);
      expect(checked('reader-punctuation-parentheses'), isTrue);
      expect(checked('reader-punctuation-dashes'), isFalse);
      expect(checked('reader-punctuation-colons'), isFalse);
      await tester.tap(find.byKey(const ValueKey('reader-punctuation-dashes')));
      await tester.pumpAndSettle();
      expect(container.read(bookPunctuationProvider('book-a'))?.dashes, isTrue);
      expect(container.read(bookPunctuationProvider('book-b')), isNull);
      expect(
        container
            .read(settingsProvider)
            .ttsPreferences
            .punctuationNarration
            .dashes,
        isFalse,
        reason: 'the default for other books is untouched',
      );
      await open();
      expect(checked('reader-punctuation-dashes'), isTrue);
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
