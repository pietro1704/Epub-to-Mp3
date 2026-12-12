import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a language code outside the presets reaches the job', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ConversionRequest? request;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConvertScreen(
            initialFilePath: '/tmp/manual.epub',
            startConversion: (value) async {
              request = value;
              return 'job';
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.widgetWithText(
      TextFormField,
      'Language code (e.g. en, pt) — optional',
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'fr');
    await tester.pumpAndSettle();
    final startButton = find.text('Start conversion');
    await tester.scrollUntilVisible(
      startButton,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(startButton);
    await tester.pumpAndSettle();
    await tester.tap(startButton);
    await tester.pumpAndSettle();

    expect(request?.language, 'fr');
  });
}
