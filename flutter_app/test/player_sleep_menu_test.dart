import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_app/features/playback/mini_player_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

void main() {
  // The mini player matches the iPhone's: no sleep timer there (it lives in the full player).
  for (final compact in [false]) {
    testWidgets('${compact ? 'Wide mini' : 'Expanded'} player sleep menu', (
      tester,
    ) async {
      final book = BookEntity(
        id: 'book-1',
        title: 'Fixture book',
        filePath: '/tmp/book.epub',
        displayFilename: 'book.epub',
        addedAt: DateTime(2025),
      );
      SharedPreferences.setMockInitialValues({
        'library.books.v1': '[${book.encode()}]',
      });
      final prefs = await SharedPreferences.getInstance();
      final player = FakeAudioPlayerService()..currentBookId = book.id;
      addTearDown(player.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            globalAudioPlayerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: compact
                  ? const MiniPlayerBar()
                  : FullPlayerSheet(player: player),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder timer([bool active = false]) => find.byIcon(
        compact
            ? active
                  ? Icons.nightlight
                  : Icons.nightlight_outlined
            : Icons.nightlight_round,
      );

      await tester.tap(timer());
      await tester.pumpAndSettle();
      expect(player.sleepTimerRemaining, 0);
      for (final choice in [
        'Off',
        '5 minutes',
        '15 minutes',
        '30 minutes',
        '45 minutes',
        '1 hour',
      ]) {
        expect(find.text(choice), findsOneWidget);
      }
      await tester.tap(find.text('5 minutes'));
      await tester.pumpAndSettle();
      expect(player.sleepTimerRemaining, 300);

      await tester.tap(timer(true));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(player.sleepTimerRemaining, 300);

      await tester.tap(timer(true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(player.sleepTimerRemaining, 0);
    });
  }
}
