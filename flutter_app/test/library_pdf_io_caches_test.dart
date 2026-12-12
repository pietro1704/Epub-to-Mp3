import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/library/cover_decoder.dart';
import 'package:flutter_app/features/library/storage/local_conversion_store.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

class _CountingJobStore extends LocalConversionJobStore {
  _CountingJobStore(super.prefs);
  int loads = 0;

  @override
  Future<LocalConversionHistory> loadHistory() {
    loads++;
    return super.loadHistory();
  }
}

/// Counts every `File` opened for an OCR sidecar; everything else goes to the real file system.
final class _SidecarOpenCounter extends IOOverrides {
  int opens = 0;

  @override
  File createFile(String path) {
    if (path.endsWith('.ocr.json')) opens++;
    return super.createFile(path);
  }
}

BookEntity _book(int i, {String? cover}) => BookEntity(
  id: 'book$i',
  title: 'Book $i',
  filePath: '/books/book$i.epub',
  displayFilename: 'book$i.epub',
  addedAt: DateTime(2026, 12, 1),
  coverBase64: cover,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('library facts (review item 15)', () {
    setUp(FakeConverterCoreJson.install);
    tearDown(() => ConverterCoreJson.shared = null);

    test('the conversion history is loaded once for a whole library', () async {
      final directory = await Directory.systemTemp.createTemp('library-facts-');
      addTearDown(() => directory.delete(recursive: true));
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final jobs = _CountingJobStore(prefs);
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          localFulltextCacheProvider.overrideWithValue(
            LocalFulltextCache(directoryProvider: () async => directory),
          ),
          localConversionJobStoreProvider.overrideWithValue(jobs),
        ],
      );
      addTearDown(container.dispose);
      await Future.wait([
        for (var i = 0; i < 12; i++)
          container.read(libraryBookFactsProvider(_book(i)).future),
      ]);
      expect(jobs.loads, 1);
    });
  });

  group('covers (review item 16)', () {
    test('a 30-book library keeps every cover decoded while scrolling', () {
      final covers = [for (var i = 0; i < 30; i++) '$_png#$i'];
      // Distinct stored strings (undecodable ones are cached too): the cache is keyed by the text.
      CoverDecoder.decodeCalls = 0;
      for (var pass = 0; pass < 3; pass++) {
        for (final cover in covers) {
          CoverDecoder.decode(cover);
        }
      }
      expect(CoverDecoder.decodeCalls, 30);
    });

    testWidgets('a library tile decodes its cover at the size it is drawn', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 120,
              height: 240,
              child: LibraryBookTile(
                book: _book(1, cover: _png),
                onTap: () {},
                onLongPress: () {},
              ),
            ),
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image)).image;
      expect(image, isA<ResizeImage>());
      final dpr = tester.view.devicePixelRatio;
      expect(
        (image as ResizeImage).width,
        lessThanOrEqualTo((240 * dpr).ceil()),
      );
    });
  });

  group('PDF OCR sidecar (review item 17)', () {
    test('turning 20 scanned pages reads the sidecar once', () {
      final dir = Directory.systemTemp.createTempSync('ocr-cache-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pdf = '${dir.path}/scan.pdf';
      final pages = {for (var p = 1; p <= 20; p++) '"$p"': '"page $p words"'};
      final words = {
        for (var p = 1; p <= 20; p++) '"$p"': '[{"start":0,"length":4,"x":0.1,"y":0.1,"width":0.2,"height":0.05}]',
      };
      String object(Map<String, String> m) =>
          '{${[for (final e in m.entries) '${e.key}:${e.value}'].join(',')}}';
      File('$pdf.ocr.json').writeAsStringSync(
        '{"pages":${object(pages)},"words":${object(words)}}',
      );
      final counter = _SidecarOpenCounter();
      IOOverrides.runWithIOOverrides(() {
        for (var p = 1; p <= 20; p++) {
          expect(pdfOcrPageText(pdf, p), 'page $p words');
          expect(pdfOcrCharacterRects(pdf, p, 600, 800), isNotEmpty);
        }
      }, counter);
      expect(counter.opens, 1);
    });

    test('a sidecar rewritten while the book is open is read again', () {
      final dir = Directory.systemTemp.createTempSync('ocr-cache-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pdf = '${dir.path}/scan.pdf';
      final sidecar = File('$pdf.ocr.json')
        ..writeAsStringSync('{"pages":{"1":"first"}}');
      expect(pdfOcrPageText(pdf, 1), 'first');
      sidecar.writeAsStringSync('{"pages":{"1":"first","2":"second page"}}');
      expect(pdfOcrPageText(pdf, 2), 'second page');
      sidecar.deleteSync();
      expect(pdfOcrPageText(pdf, 1), '');
    });
  });
}
