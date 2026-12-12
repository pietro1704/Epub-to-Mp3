import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/l10n/app_localizations_en.dart';
import 'package:flutter_app/l10n/app_localizations_es.dart';
import 'package:flutter_app/l10n/app_localizations_pt.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

// iPhone player.* strings: remaining/estimatedRemaining, preparingAudio,
// chapterOf, openReaderAtPlayback, and reader/audio divergence actions.
void main() {
  test('the remaining time is announced with its unit text and estimated variant', () {
    final en = AppLocalizationsEn();
    final pt = AppLocalizationsPt();
    final es = AppLocalizationsEs();
    expect(playerRemainingLabel(en, durationSeconds: 120, formatted: '1:30'), '1:30 remaining');
    expect(playerRemainingLabel(pt, durationSeconds: 120, formatted: '1:30'), '1:30 restantes');
    expect(
      playerRemainingLabel(en, durationSeconds: 120, formatted: '1:30', estimated: true),
      'About 1:30 remaining',
    );
    expect(
      playerRemainingLabel(pt, durationSeconds: 120, formatted: '1:30', estimated: true),
      'Aproximadamente 1:30 restantes',
    );
    expect(
      playerRemainingLabel(es, durationSeconds: 120, formatted: '1:30', estimated: true),
      'Aproximadamente 1:30 restantes',
    );
  });

  test('without a duration yet the player says the audio is being prepared', () {
    expect(playerRemainingLabel(AppLocalizationsEn(), durationSeconds: 0, formatted: '0:00'), 'Preparing audio…');
    expect(playerRemainingLabel(AppLocalizationsPt(), durationSeconds: 0, formatted: '0:00'), 'Preparando áudio…');
  });

  test('chapter-of-N and divergence action labels match the iPhone 16e', () {
    final en = AppLocalizationsEn();
    final pt = AppLocalizationsPt();
    final es = AppLocalizationsEs();

    expect(
      playerChapterPositionLabel(en, currentIndex: 1, totalChapters: 5, chapterTitle: 'Arrival'),
      'Chapter 2 of 5 · Arrival',
    );
    expect(
      playerChapterPositionLabel(pt, currentIndex: 0, totalChapters: 3),
      'Capítulo 1 de 3',
    );
    expect(
      playerChapterPositionLabel(es, currentIndex: 2, totalChapters: 4),
      'Capítulo 3 de 4',
    );

    expect(en.openReaderAtPlayback, 'Open reader at playback position');
    expect(pt.openReaderAtPlayback, 'Abrir o leitor na posição do áudio');
    expect(es.openReaderAtPlayback, 'Abrir el lector en la posición de reproducción');

    expect(en.playerDivergenceListen, 'Listen from this page');
    expect(pt.playerDivergenceListen, 'Ouvir desta página');
    expect(es.playerDivergenceListen, 'Escuchar desde esta página');
    expect(en.playerDivergenceListenPage(4), 'Listen from this page (p. 4)');
    expect(pt.playerDivergenceListenPage(4), 'Ouvir desta página (p. 4)');
    expect(en.playerDivergenceReturn, 'Back to the audio');
    expect(pt.playerDivergenceReturn, 'Voltar ao áudio');
  });

  testWidgets('FullPlayerSheet shows chapter-of-N and announces estimated remaining when streaming', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService()
      ..currentBookId = 'book-1'
      ..duration = const Duration(seconds: 180);
    await player.setQueue([
      ChapterProgress(
        index: 0,
        name: 'Opening',
        status: 'running',
        downloadUrl: 'growing://req-1',
      ),
      ChapterProgress(
        index: 1,
        name: 'Second',
        status: 'pending',
      ),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: FullPlayerSheet(
              player: player,
              bookTitle: 'Test Book',
              bookId: 'book-1',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Chapter 1 of 2 · Opening'), findsOneWidget);
    expect(find.text('≈ −3:00'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Open reader at playback position'),
      findsOneWidget,
    );
  });
}
