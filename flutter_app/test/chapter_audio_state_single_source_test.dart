// DOWNLOAD-STATE-SINGLE-SOURCE-20261201: the reader contents, the player contents and the
// Conversions tab read the same record and change together.
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/conversion/jobs_list_screen.dart';
import 'package:flutter_app/features/conversion/local_conversion_job.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_toc_audio_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

// The player list marks a chapter with the indicator; the reader contents with its row control.
Finder _marks(ChapterAudioState state) => find.byWidgetPredicate(
  (w) =>
      (w is ChapterAudioIndicator && w.state == state) ||
      (w is ChapterRowControl &&
          w.row.action ==
              switch (state) {
                ChapterAudioState.ready => ChapterRowAction.remove,
                ChapterAudioState.converting => ChapterRowAction.working,
                ChapterAudioState.failed => ChapterRowAction.retry,
              }),
);

void main() {
  testWidgets('start, finish and cancel reach all three views', (tester) async {
    FakeConverterCoreJson.install();
    tester.view.physicalSize = const Size(2400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService()..currentBookId = 'book';
    final coordinator = ConversionJobCoordinator(LocalConversionJobStore(prefs));
    var job = await coordinator.createJob(
      bookId: 'book',
      jobId: 'local-book',
      chapters: const [
        LocalConversionChapterSpec(0, 'One'),
        LocalConversionChapterSpec(1, 'Two'),
      ],
    );
    const queue = [
      ChapterProgress(index: 0, name: 'One', status: 'pending'),
      ChapterProgress(index: 1, name: 'Two', status: 'pending'),
    ];

    var downloads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Row(
            children: [
              SizedBox(
                width: 800,
                child: Material(
                  child: PlayerChapterList(chapters: queue, player: player),
                ),
              ),
              const SizedBox(width: 600, child: JobsListScreen()),
              SizedBox(
                width: 1000,
                child: InstantReaderView(
                  fulltext: EbookFulltext.fromJson({
                    'jobId': 'book',
                    'bookTitle': 'Synthetic',
                    'chapters': [
                      {'index': 0, 'name': 'One', 'text': 'First.'},
                      {'index': 1, 'name': 'Two', 'text': 'Second.'},
                    ],
                  }),
                  bookId: 'book',
                  player: player,
                  downloadActions: ReaderDownloadActions(
                    downloadAll: () async => downloads++,
                    cancel: () async {},
                    retryFrom: (_) async {},
                    downloadChapter: (_) async {},
                    removeChapter: (_) async {},
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final contents = find.byKey(const ValueKey('reader-tool-contents'));
    if (contents.evaluate().isNotEmpty) {
      await tester.tap(contents);
    } else {
      await tester.tap(find.byKey(const ValueKey('reader-overflow-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reader-menu-contents')));
    }
    await tester.pumpAndSettle();

    // Spinners never settle.
    Future<void> frames() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void expectViews({required int converting, required int ready, required int done}) {
      expect(_marks(ChapterAudioState.converting), findsNWidgets(converting * 2));
      expect(_marks(ChapterAudioState.ready), findsNWidgets(ready * 2));
      expect(find.textContaining('$done of 2 chapters'), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('contents-download-all')));
    await tester.pump();
    expect(downloads, 1);
    final progress = find.byKey(const ValueKey('contents-download-progress'));

    job = await coordinator.markChapterRunning(job, 0);
    await frames();
    expect(find.descendant(of: progress, matching: find.text('0/2')), findsOneWidget);
    expectViews(converting: 1, ready: 0, done: 0);

    job = await coordinator.completeChapter(job, 0, '/synthetic/0.mp3');
    job = await coordinator.markChapterRunning(job, 1);
    await frames();
    expectViews(converting: 1, ready: 1, done: 1);
    expect(find.descendant(of: progress, matching: find.text('1/2')), findsOneWidget);

    await coordinator.cancel(job);
    await frames();
    expectViews(converting: 0, ready: 1, done: 1);
    expect(progress, findsNothing);
  });
}
