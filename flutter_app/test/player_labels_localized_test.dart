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

/// A8 parity run (dd9aab403): the speed and chapter controls were announced in English
/// ("Speed 1.0x", "Playback speed", "Previous chapter") on a pt-BR device. The 16e reads
/// player.speed / player.previousChapter / player.nextChapter from Localizable.strings.
void main() {
  for (final full in [false, true]) {
    testWidgets('${full ? 'Expanded' : 'Mini'} player labels follow the pt locale', (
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
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            globalAudioPlayerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: full ? FullPlayerSheet(player: player) : const MiniPlayerBar(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (full) {
        expect(find.byTooltip('Capítulo anterior'), findsOneWidget);
        expect(find.byTooltip('Próximo capítulo'), findsOneWidget);
        expect(find.byTooltip('Previous chapter'), findsNothing);
        expect(find.byTooltip('Next chapter'), findsNothing);
      } else {
        expect(find.byTooltip('Velocidade de reprodução'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('^Velocidade de reprodução')), findsWidgets);
        expect(find.bySemanticsLabel(RegExp('Speed')), findsNothing);
      }
      semantics.dispose();
    });
  }
}
