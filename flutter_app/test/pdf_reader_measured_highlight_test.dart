import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/screens/pdf_reader_screen.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/services/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

class _TaggedPlayer extends FakeAudioPlayerService {
  _TaggedPlayer(this.item);

  final Uri item;

  @override
  Uri get currentAudioUri => item;
}

class _AlignmentMetadata extends FakeConverterCoreJson {
  final read = Completer<void>();

  @override
  List<Map<String, dynamic>> speechAlignment(Uint8List tag) {
    read.complete();
    return [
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
    ];
  }
}

void main() {
  testWidgets(
    'PDF prefers a placed word and keeps the sentence when unplaced',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final metadata = _AlignmentMetadata();
      ConverterCoreJson.shared = metadata;
      const page = 'A synthetic sentence with 12 lanterns.';
      final book = EbookFulltext(
        jobId: 'job',
        chapters: [FulltextChapter(index: 1, text: page, sourcePath: 'page-1')],
      );
      final map = PdfReadingAudioMap(book.chapters, [page]);
      final directory = Directory.systemTemp.createTempSync('pdf-alignment-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final audio = File('${directory.path}/chapter.mp3')
        ..writeAsBytesSync([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0]);
      final player = _TaggedPlayer(audio.uri)
        ..currentBookId = 'pdf'
        ..duration = const Duration(seconds: 2);
      await player.setQueue(const [ChapterProgress(index: 0)]);
      addTearDown(player.dispose);
      final highlight = ValueNotifier<PdfHighlight?>(null);
      addTearDown(highlight.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PdfReaderScreen(
            bookId: 'pdf',
            title: 'Narration',
            filePath: '${directory.path}/book.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async => map,
            followNarration: pdfFollowPositions(
              player,
              'pdf',
              () async => book,
            ),
            highlight: highlight,
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await player.play();
      await player.seek(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.runAsync(
        () => metadata.read.future.timeout(
          const Duration(seconds: 1),
          onTimeout: () {},
        ),
      );
      await player.seek(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(
        (highlight.value?.page, highlight.value?.start, highlight.value?.end),
        (0, 2, 11),
      );

      await player.seek(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();
      expect(
        (highlight.value?.page, highlight.value?.start, highlight.value?.end),
        (0, 0, page.length),
      );
    },
  );
}
