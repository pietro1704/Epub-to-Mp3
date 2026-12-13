import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

void main() {
  for (final cached in [false, true]) {
    testWidgets(
      'opening a legacy scan ${cached ? 'with' : 'without'} cached fulltext repairs OCR boxes',
      (tester) async {
        final directory = Directory.systemTemp.createTempSync('ocr_reader_');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/scan.pdf';
        File(path).createSync();
        const words =
            '[{"start":0,"length":4,"x":0.1,"y":0.2,"width":0.2,"height":0.1}]';
        final sidecar = File('$path.ocr.json');
        sidecar.writeAsStringSync(
          '{"pages":{"1":"O gato","2":"gato"},"words":{"2":$words}}',
        );
        final book = BookEntity(
          id: 'legacy-scan',
          title: 'Legacy scan',
          filePath: path,
          displayFilename: 'scan.pdf',
          addedAt: DateTime(2025),
        );
        SharedPreferences.setMockInitialValues({
          'library.books.v1': '[${book.encode()}]',
        });
        final prefs = await SharedPreferences.getInstance();
        final player = FakeAudioPlayerService();
        final cache = _FulltextCache(cached);
        const channel = MethodChannel('test/ocr-reader');
        final calls = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) {
          calls.add(call.method);
          expect(call.arguments['path'], path);
          switch (call.method) {
            case 'pdfOcrPageWords':
              expect(call.arguments['page'], 1);
              return SynchronousFuture<Object?>({
                'text': 'gato',
                'words': words,
              });
            case 'pdfOcrPageWordsSet':
              expect(call.arguments['page'], '1');
              final boxes = jsonDecode(call.arguments['words'] as String);
              final stored = jsonDecode(
                sidecar.readAsStringSync(),
              ) as Map<String, dynamic>;
              (stored['words'] as Map)['1'] = boxes;
              sidecar.writeAsStringSync(jsonEncode(stored));
              return SynchronousFuture<Object?>('{}');
            default:
              fail(
                'Opening the PDF must not parse or replace its text: ${call.method}',
              );
          }
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPrefsProvider.overrideWithValue(prefs),
              localFulltextCacheProvider.overrideWithValue(cache),
              globalAudioPlayerProvider.overrideWithValue(player),
              embeddedConverterProvider.overrideWithValue(
                AndroidEmbeddedConverter(channel: channel),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const BookOpenScreen(bookId: 'legacy-scan'),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(PdfReaderScreen), findsOneWidget);
        expect(cache.reads, greaterThan(0));
        expect(calls.where((c) => c.startsWith('pdfOcr')), ['pdfOcrPageWords', 'pdfOcrPageWordsSet']);
        expect(pdfOcrSearchHits(path, 'gato').map((hit) => hit.start), [2, 0]);
        expect(pdfOcrCharacterRects(path, 1, 100, 100)[2].left, 10);
        expect(pdfOcrCharacterRects(path, 2, 100, 100).first.left, 10);
        await tester.pumpWidget(const SizedBox.shrink());
        await player.dispose();
      },
    );
  }
}

class _FulltextCache extends LocalFulltextCache {
  _FulltextCache(this.cached);

  final bool cached;
  int reads = 0;

  @override
  Future<EbookFulltext?> read(String bookId) {
    reads++;
    return SynchronousFuture(
      cached
          ? EbookFulltext.fromJson({
              'jobId': bookId,
              'bookTitle': 'Legacy scan',
              'chapters': [
                {'index': 0, 'name': 'Page 1', 'text': 'O gato'},
              ],
            })
          : null,
    );
  }
}
