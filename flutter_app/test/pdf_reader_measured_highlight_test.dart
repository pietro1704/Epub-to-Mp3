import 'dart:async';

import 'support/reader_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/playback/measured_speech_alignment.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

class _TaggedPlayer extends FakeAudioPlayerService {
  @override
  Uri currentAudioUri = Uri.file('/tmp/chapter.mp3');
}

void main() {
  testWidgets(
    'PDF prefers a placed word and keeps the sentence when unplaced',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      FakeConverterCoreJson.install();
      addTearDown(() => ConverterCoreJson.shared = null);
      const page = 'A synthetic sentence with 12 lanterns.';
      const nextPage = 'The story continues.';
      final book = EbookFulltext(
        jobId: 'job',
        chapters: [
          FulltextChapter(
            index: 1,
            text: 'A synthetic sentence with 12 lanterns Unprinted. $nextPage',
            sourcePath: 'page-1',
          ),
        ],
      );
      final map = PdfReadingAudioMap(book.chapters, [page, nextPage]);
      final player = _TaggedPlayer()
        ..currentBookId = 'pdf'
        ..duration = const Duration(seconds: 6);
      await player.setQueue(const [ChapterProgress(index: 0)]);
      addTearDown(player.dispose);
      final highlight = ValueNotifier<PdfHighlight?>(null);
      addTearDown(highlight.dispose);
      final alignment = Completer<MeasuredSpeechAlignment>();
      final newerItem = Completer<MeasuredSpeechAlignment>();
      final originalItem = player.currentAudioUri;

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'pdf',
              title: 'Narration',
              filePath: '/tmp/book.pdf',
              prefs: prefs,
              loadDocument: () async {},
              loadNarration: () async => map,
              followNarration: pdfFollowPositions(
                player,
                'pdf',
                () async => book,
                readAlignment: (uri) =>
                    (uri == originalItem ? alignment : newerItem).future,
              ),
              highlight: highlight,
              viewerBuilder: (context, path, initialPage, onPageChanged) =>
                  const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> seek(int milliseconds) async {
        await player.seek(Duration(milliseconds: milliseconds));
        await tester.pumpAndSettle();
      }

      void expectSentence() {
        expect(highlight.value?.page, 0);
        expect(highlight.value?.start, 0);
        expect(highlight.value?.end, page.length);
        expect(highlight.value?.measured, isFalse);
      }

      await player.play();
      await seek(200);
      expectSentence();

      alignment.complete(
        MeasuredSpeechAlignment([
          {
            'version': 1,
            'text': 'A synthetic sentence',
            'sourceOffset': 0,
            'words': [
              {'location': 2, 'length': 9, 'start': 0, 'end': 1},
            ],
          },
          {
            'version': 1,
            'text': 'twelve lanterns',
            'audioStart': 1,
            'words': [
              {'location': 0, 'length': 6, 'start': 0, 'end': 1},
            ],
          },
          {
            'version': 1,
            'text': 'Unprinted',
            'audioStart': 2,
            'words': [
              {'location': 0, 'length': 9, 'start': 0, 'end': 1},
            ],
          },
          {
            'version': 1,
            'text': nextPage,
            'audioStart': 3,
            'words': [
              {'location': 4, 'length': 5, 'start': 0, 'end': 1},
            ],
          },
        ]),
      );

      await seek(500);
      expect(highlight.value?.page, 0);
      expect(highlight.value?.start, 2);
      expect(highlight.value?.end, 11);
      expect(highlight.value?.measured, isTrue);

      // Expanded digits cannot be found in the source and the unprinted word
      // has no glyphs on any PDF page.
      for (final milliseconds in [1500, 2500]) {
        await seek(milliseconds);
        expectSentence();
      }

      await seek(3500);
      expect(highlight.value?.page, 1);
      expect(highlight.value?.start, 4);
      expect(highlight.value?.end, 9);
      expect(highlight.value?.measured, isTrue);

      player.currentAudioUri = Uri.file('/tmp/replaced-chapter.mp3');
      await seek(500);
      expectSentence();
      newerItem.complete(MeasuredSpeechAlignment([]));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
