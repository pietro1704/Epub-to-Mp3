import 'package:flutter/material.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a manual conversion logs the same [voice] line as listening', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final lines = <String>[];
    final previous = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) lines.add(message);
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConvertScreen(
            initialFilePath: '/tmp/manual.epub',
            startConversion: (value) async => 'job',
          ),
        ),
      ),
    );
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
    debugPrint = previous;

    expect(lines.where((l) => l.startsWith('[voice] language=')), hasLength(1));
    expect(lines.join('\n'), contains('source=manual engine='));
  });
}
