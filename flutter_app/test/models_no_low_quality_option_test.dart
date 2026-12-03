import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/screens/settings_screen.dart';
import 'package:flutter_app/services/conversion/embedded_converter.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The catalog has no Low voices left, so the Models screen offers no "show low-quality" option.
class _Converter extends UnavailableEmbeddedConverter {
  @override
  Future<String> ttsModels() async => '{"schema_version":3,"providers":[],"entries":[]}';
}

void main() {
  for (final locale in const ['en', 'pt', 'es']) {
    testWidgets('the downloads card has no low-quality switch ($locale)', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            embeddedConverterProvider.overrideWithValue(_Converter()),
            ttsModelRootProvider.overrideWith((ref) async => '/fixture'),
          ],
          child: MaterialApp(
            locale: Locale(locale),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: InstalledNarrationModelsCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SwitchListTile), findsNothing);
    });
  }
}
