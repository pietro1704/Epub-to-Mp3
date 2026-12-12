import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/conversion/local_conversion_record.dart';
import 'package:flutter_app/features/library/storage/local_conversion_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_toc_audio_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

import 'package:shared_preferences/shared_preferences.dart';

EbookFulltext _book() => EbookFulltext.fromJson({
  'jobId': 'b',
  'bookTitle': 'Sample',
  'chapters': [
    for (var i = 0; i < 3; i++)
      {'index': i, 'name': 'Chapter $i', 'text': 'Text of chapter $i.'},
  ],
});

void main() {
  setUp(FakeConverterCoreJson.install);
  testWidgets(
    'contents menu retries from the first failed chapter and downloads the rest',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LocalConversionJobStore(prefs);
      await store.save(
        LocalConversionJob(
          bookId: 'b',
          jobId: 'local-b',
          status: LocalConversionJobStatus.running,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
          chapters: const [
            LocalConversionChapter(
              index: 0,
              name: 'Chapter 0',
              status: 'completed',
              outputPath: '/a/0.mp3',
            ),
            LocalConversionChapter(
              index: 1,
              name: 'Chapter 1',
              status: 'failed',
              error: 'boom',
            ),
          ],
        ),
      );
      final calls = <String>[];
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            localConversionJobStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: InstantReaderView(
                fulltext: _book(),
                bookId: 'b',
                downloadActions: ReaderDownloadActions(
                  downloadAll: () async => calls.add('all'),
                  cancel: () async => calls.add('cancel'),
                  retryFrom: (i) async => calls.add('retry$i'),
                  downloadChapter: (i) async => calls.add('download$i'),
                  removeChapter: (i) async => calls.add('remove$i'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> openContentsMenu() async {
        final recent = find.descendant(
          of: find.byKey(const ValueKey('reader-recent-tool')),
          matching: find.byIcon(Icons.list),
        );
        final barTool = find.byKey(const ValueKey('reader-tool-contents'));
        if (barTool.evaluate().isNotEmpty) {
          await t.tap(barTool);
        } else if (recent.evaluate().isNotEmpty) {
          await t.tap(find.byKey(const ValueKey('reader-recent-tool')));
        } else {
          await t.tap(find.byKey(const ValueKey('reader-overflow-menu')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const ValueKey('reader-menu-contents')));
        }
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('contents-download-menu')));
        await t.pumpAndSettle();
      }

      await openContentsMenu();
      expect(find.text('Cancel downloads'), findsNothing);
      await t.tap(find.text('Retry failed chapters'));
      await t.pumpAndSettle();
      expect(calls, ['retry1']);

      await openContentsMenu();
      await t.tap(find.text('Download for offline'));
      await t.pumpAndSettle();
      expect(calls, ['retry1', 'all']);

      await openContentsMenu();
      expect(find.text('Share available audio'), findsNothing);
      expect(calls, ['retry1', 'all']);
    },
  );

  testWidgets(
    'each contents row says what its audio is and offers one action',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LocalConversionJobStore(prefs);
      await store.save(
        LocalConversionJob(
          bookId: 'b',
          jobId: 'local-b',
          status: LocalConversionJobStatus.running,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
          chapters: const [
            LocalConversionChapter(
              index: 0,
              name: 'Chapter 0',
              status: 'completed',
              outputPath: '/a/0.mp3',
            ),
            LocalConversionChapter(
              index: 1,
              name: 'Chapter 1',
              status: 'failed',
              error: 'boom',
            ),
          ],
        ),
      );
      final calls = <String>[];
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            localConversionJobStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: InstantReaderView(
                fulltext: _book(),
                bookId: 'b',
                downloadActions: ReaderDownloadActions(
                  downloadAll: () async {},
                  cancel: () async {},
                  retryFrom: (_) async {},
                  downloadChapter: (i) async => calls.add('download$i'),
                  removeChapter: (i) async => calls.add('remove$i'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final bar = find.byKey(const ValueKey('reader-tool-contents'));
      if (bar.evaluate().isNotEmpty) {
        await t.tap(bar);
      } else {
        await t.tap(find.byKey(const ValueKey('reader-overflow-menu')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('reader-menu-contents')));
      }
      await t.pumpAndSettle();

      expect(find.text('downloaded'), findsOneWidget);
      expect(find.text('Download failed'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chapter-row-download')));
      await t.pumpAndSettle();
      expect(calls, ['download2']);
      await t.tap(find.byKey(const ValueKey('chapter-row-remove')));
      await t.pumpAndSettle();
      expect(find.text('Remove download'), findsOneWidget);
      expect(calls, [
        'download2',
      ], reason: 'removal waits for the confirmation');
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(calls, ['download2', 'remove0']);
    },
  );
}
