import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/features/conversion/pdf_ocr_preparer.dart';

void main() {
  late Directory dir;
  late String pdf;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pdf-ocr');
    pdf = '${dir.path}/scan.pdf';
    File(pdf).writeAsBytesSync([1]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('reads each image page once and stores its text', () async {
    final stored = <int, String?>{};
    final preparer = PdfOcrPreparer(
      listPages: (_) async => [2, 3],
      recognize: (_, page) async => 'texto $page',
      store: (_, page, text) async => stored[page] = text,
    );
    expect(await preparer.prepare(pdf), 2);
    expect(stored, {2: 'texto 2', 3: 'texto 3'});
  });

  test('skips pages already stored in the sidecar and non-PDF books', () async {
    File('$pdf.ocr.json').writeAsStringSync(
      jsonEncode({
        'pages': {'2': 'ja lida'},
      }),
    );
    final read = <int>[];
    final preparer = PdfOcrPreparer(
      listPages: (_) async => [2, 3],
      recognize: (_, page) async {
        read.add(page);
        return 'x';
      },
      store: (_, _, _) async {},
    );
    expect(await preparer.prepare(pdf), 1);
    expect(read, [3]);
    expect(await preparer.prepare('${dir.path}/book.epub'), 0);
  });

  test('a page that fails or reads blank is skipped, not fatal', () async {
    final preparer = PdfOcrPreparer(
      listPages: (_) async => [1, 2],
      recognize: (_, page) async =>
          page == 1 ? throw StateError('boom') : '   ',
      store: (_, _, _) async => fail('nothing to store'),
    );
    expect(await preparer.prepare(pdf), 0);
  });

  // Parity with Apple #1926: the wait shows which page is read; the total counts only the
  // pages that still need OCR.
  test('reports "page N of M" for each page still to read', () async {
    File('$pdf.ocr.json').writeAsStringSync(
      jsonEncode({
        'pages': {'2': 'ja lida'},
      }),
    );
    final seen = <String>[];
    final preparer = PdfOcrPreparer(
      listPages: (_) async => [2, 3, 5],
      recognize: (_, page) async => 'texto $page',
      store: (_, page, text) async {},
    );
    await preparer.prepare(
      pdf,
      onProgress: (page, total) => seen.add('$page/$total'),
    );
    expect(seen, ['3/2', '5/2']);
  });

  // Parity with Apple #1932: pages stored by an earlier build have text but no word boxes; they are
  // read again in the background, once each, and only the boxes are written.
  test('reads again, once, the stored pages that have no word boxes', () async {
    File('$pdf.ocr.json').writeAsStringSync(
      jsonEncode({
        'pages': {'2': 'gato dorme', '3': 'outra'},
        'words': {
          '3': [
            {'start': 0, 'length': 5, 'x': 0, 'y': 0, 'width': 1, 'height': 1},
          ],
        },
      }),
    );
    final again = <String>[];
    final preparer = PdfOcrPreparer(
      listPages: (_) async => [2, 3],
      recognize: (_, _) async => null,
      store: (_, _, _) async {},
      rebox: (_, page, text) async => again.add('$page:$text'),
    );
    expect(await preparer.reboxMissing(pdf), 1);
    expect(again, ['2:gato dorme']);
    expect(await preparer.reboxMissing(pdf), 0);
    expect(again.length, 1);
  });

  test('words recognised again are aligned to the stored text', () {
    final json = PdfOcrPreparer.alignWords(
      jsonEncode([
        {
          'start': 0,
          'length': 4,
          'x': 0.1,
          'y': 0.2,
          'width': 0.1,
          'height': 0.1,
        },
        {
          'start': 5,
          'length': 5,
          'x': 0.3,
          'y': 0.2,
          'width': 0.1,
          'height': 0.1,
        },
      ]),
      'gato dorme',
      'O gato dorme',
    );
    final words = (jsonDecode(json) as List).cast<Map>();
    expect(words.map((w) => w['start']), [2, 7]);
    expect(words.map((w) => w['length']), [4, 5]);
  });
}
