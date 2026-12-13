import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reader_scope.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

void main() {
  setUpAll(FakeConverterCoreJson.install);

  for (final enabled in [true, false]) {
    testWidgets('PDF remote seek respects narration follow ($enabled)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'readerAutoScroll': enabled});
      final prefs = await SharedPreferences.getInstance();
      const bookId = 'remote-jump-pdf';
      const firstPage = 'The first page begins. The story continues here.';
      const secondPage = 'A different page for the manual turn.';
      const book = EbookFulltext(
        jobId: 'pdf',
        chapters: [
          FulltextChapter(index: 0, text: firstPage, sourcePath: 'page-1'),
          FulltextChapter(index: 1, text: secondPage, sourcePath: 'page-2'),
        ],
      );
      final narration = PdfReadingAudioMap(book.chapters, [
        firstPage,
        secondPage,
      ]);
      final player = FakeAudioPlayerService()
        ..currentBookId = bookId
        ..duration = const Duration(seconds: 60);
      await player.setQueue(const [ChapterProgress(index: 0)]);
      final handler = BackgroundAudioHandler(player);
      addTearDown(handler.dispose);
      final providers = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          backgroundAudioHandlerProvider.overrideWithValue(handler),
        ],
      );
      addTearDown(providers.dispose);
      providers.read(remotePlayStartSyncProvider);
      providers.read(currentlyReadingBookIdProvider.notifier).set(bookId);

      final visits = <int>[];
      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: bookId,
              title: 'A synthetic PDF',
              filePath: '/tmp/remote-jump.pdf',
              prefs: prefs,
              loadDocument: () async {},
              loadNarration: () async => narration,
              followNarration: pdfFollowPositions(
                player,
                bookId,
                () async => book,
              ),
              narrationPairRequest: () =>
                  providers.read(readerPairRequestProvider),
              viewerBuilder: (context, path, page, onPageChanged) => TextButton(
                onPressed: () => onPageChanged(2),
                child: Text('Viewer page $page'),
              ),
              goToPage: (page) async => visits.add(page),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await player.seek(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Viewer page 1'));
      await tester.pumpAndSettle();
      await player.seek(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Viewer page 2'), findsOneWidget);
      expect(
        visits,
        isEmpty,
        reason: 'ordinary playback stays on the manual page',
      );

      await handler.seek(const Duration(seconds: 45));
      await tester.pumpAndSettle();
      expect(
        find.text(enabled ? 'Viewer page 1' : 'Viewer page 2'),
        findsOneWidget,
      );
      expect(visits, enabled ? [1] : <int>[]);

      if (enabled) {
        await tester.tap(find.text('Viewer page 1'));
        await tester.pumpAndSettle();
        await player.seek(const Duration(seconds: 50));
        await tester.pumpAndSettle();
        expect(find.text('Viewer page 2'), findsOneWidget);
        expect(visits, [1], reason: 'the explicit request was already used');
      }
    });
  }
}
