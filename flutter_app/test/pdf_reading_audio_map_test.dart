// Parity with the Apple PDFReadingAudioMap: pages of the PDF viewer are placed on the
// narration axis of the shared Rust chapters, so listening can start at a page.

import 'dart:async';
import 'dart:ui' show TextRange;

import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

FulltextChapter _chapter(int index, String text, int startPage) =>
    FulltextChapter(index: index, text: text, sourcePath: 'page-$startPage');

const _p1 = 'Primeira pagina com bastante texto para narrar aqui.';
const _p2 = 'Segunda pagina continua a historia com novas frases.';
const _p3 = 'Terceira pagina termina o capitulo com um final.';

void main() {
  // The matching is converter-core's: these run against the built library (EPUB2MP3_CONVERTER_FFI).
  group(
    'with the converter library',
    () {
      test('a long PDF is mapped without holding the UI isolate', () async {
        final texts = [
          for (var page = 0; page < 1000; page++)
            'Pagina $page conta uma parte diferente da historia narrada.',
        ];
        var ticks = 0;
        final timer = Timer.periodic(
          const Duration(milliseconds: 1),
          (_) => ticks++,
        );
        final map = await buildPdfReadingAudioMap([
          _chapter(0, texts.join(' '), 1),
        ], texts);
        timer.cancel();
        expect(ticks, greaterThan(0));
        expect(map.anchor(999), isNotNull);
      });

      test('each page maps to its start inside the chapter text', () {
        final chapter = _chapter(0, '$_p1 $_p2 $_p3', 1);
        final map = PdfReadingAudioMap([chapter], [_p1, _p2, _p3]);
        expect(map.anchor(0)?.scalarOffset, 0);
        expect(map.anchor(1)?.scalarOffset, _p1.length + 1);
        expect(map.anchor(2)?.scalarOffset, _p1.length + _p2.length + 2);
        expect(map.anchor(1)?.chapterPosition, 0);
      });

      test('a running header and page number do not unmap the page', () {
        final chapter = _chapter(0, '$_p1 $_p2 $_p3', 1);
        final map = PdfReadingAudioMap(
          [chapter],
          [
            'Livro Titulo\n$_p1\n1',
            'Livro Titulo\n$_p2\n2',
            'Livro Titulo\n$_p3\n3',
          ],
        );
        expect(map.anchor(0), isNotNull);
        expect(map.anchor(1)?.scalarOffset, _p1.length + 1);
        expect(map.anchor(2)?.scalarOffset, _p1.length + _p2.length + 2);
      });

      test(
        'a repeated paragraph resolves in page order, not to the first match',
        () {
          const same = 'Texto repetido em duas paginas do mesmo capitulo.';
          final chapter = _chapter(0, '$same $same', 1);
          final map = PdfReadingAudioMap([chapter], [same, same]);
          expect(map.anchor(1)?.scalarOffset, same.length + 1);
        },
      );

      test('a page whose text is not in the narration fails closed', () {
        final chapter = _chapter(0, _p1, 1);
        final map = PdfReadingAudioMap(
          [chapter],
          [_p1, 'Nada a ver com o capitulo narrado.'],
        );
        expect(map.anchor(1), isNull);
        expect(map.playbackAnchor(1), isNull);
      });

      test(
        'listening from a textless page starts at the next page with text',
        () {
          final chapter = _chapter(0, '$_p1 $_p2', 1);
          final map = PdfReadingAudioMap([chapter], [_p1, '  ', _p2]);
          expect(map.playbackAnchor(1)?.scalarOffset, _p1.length + 1);
        },
      );

      test('chapters keep their own pages', () {
        final map = PdfReadingAudioMap(
          [_chapter(0, '$_p1 $_p2', 1), _chapter(1, _p3, 3)],
          [_p1, _p2, _p3],
        );
        expect(map.anchor(2)?.chapterPosition, 1);
        expect(map.anchor(2)?.scalarOffset, 0);
      });

      test('a narration offset resolves to the page that holds it', () {
        final chapter = _chapter(0, '$_p1 $_p2 $_p3', 1);
        final map = PdfReadingAudioMap([chapter], [_p1, _p2, _p3]);
        expect(map.pageAt(chapterPosition: 0, scalarOffset: 3), 0);
        expect(map.pageAt(chapterPosition: 0, scalarOffset: _p1.length + 5), 1);
      });

      test('an OCR-read page (no text layer) starts on itself, not on the next page', () {
        const ocr = 'Texto lido por reconhecimento optico na pagina escaneada.';
        final chapter = _chapter(0, '$_p1 $ocr $_p3', 1);
        final map = PdfReadingAudioMap([chapter], [_p1, '', _p3]);
        expect(map.playbackAnchor(1)?.scalarOffset, _p1.length + 1);
        expect(
          map.playbackAnchor(2)?.scalarOffset,
          _p1.length + ocr.length + 2,
        );
      });

      test(
        'a trailing OCR page of a chapter starts after the last text page',
        () {
          const ocr = 'Ultima pagina escaneada do capitulo lida por OCR aqui.';
          final chapter = _chapter(0, '$_p1 $ocr', 1);
          final map = PdfReadingAudioMap([chapter], [_p1, '']);
          final start = _p1.length + 1;
          expect(map.playbackAnchor(1)?.scalarOffset, start);
          expect(
            map.displayWord(
              PdfNarrationPosition(
                0,
                start,
                TextRange(start: start, end: start + 6),
              ),
            ),
            isNull,
            reason:
                'The OCR anchor locates the page but carries no word glyphs',
          );
        },
      );

      test('a page whose line differs between extractors still maps by its matching lines', () {
        const lines = [
          'A primeira linha da pagina segue o texto narrado.',
          'A segunda linha da pagina segue o texto narrado.',
          'A terceira linha da pagina segue o texto narrado.',
          'A quarta linha da pagina segue o texto narrado.',
          'A quinta linha da pagina segue o texto narrado.',
        ];
        final chapter = _chapter(0, '${lines.join(' ')} $_p3', 1);
        final damaged = [...lines]
          ..[2] = 'A terc3ira l1nha da p4gina difere na extracao.';
        final map = PdfReadingAudioMap([chapter], [damaged.join('\n'), _p3]);
        expect(map.anchor(0)?.scalarOffset, 0);
        expect(map.anchor(1)?.scalarOffset, lines.join(' ').length + 1);
      });

      test('a page with most lines unmatched still fails closed', () {
        const lines = [
          'A primeira linha da pagina segue o texto narrado.',
          'A segunda linha da pagina segue o texto narrado.',
          'A terceira linha da pagina segue o texto narrado.',
        ];
        final chapter = _chapter(0, lines.join(' '), 1);
        final map = PdfReadingAudioMap(
          [chapter],
          [
            '${lines.first}\nOutra coisa totalmente diferente aqui no meio.\nMais um trecho que nao existe na narracao do livro.',
          ],
        );
        expect(map.anchor(0), isNull);
      });

      test(
        'a narrated range resolves to its page and the characters shown there',
        () {
          final chapter = _chapter(0, '$_p1 $_p2 $_p3', 1);
          final map = PdfReadingAudioMap(
            [chapter],
            [
              'Livro Titulo\n$_p1\n1',
              'Livro Titulo\n$_p2\n2',
              'Livro Titulo\n$_p3\n3',
            ],
          );
          final start = _p1.length + 1;
          final range = map.displayRange(
            chapterPosition: 0,
            start: start,
            end: start + 'Segunda pagina'.length,
          );
          expect(range?.page, 1);
          // The page text starts with the running header line, which narration omits.
          expect(range?.start, 'Livro Titulo\n'.length);
          expect(range?.end, 'Livro Titulo\n'.length + 'Segunda pagina'.length);
        },
      );

      test(
        'a narrated range outside every mapped page has no display range',
        () {
          final map = PdfReadingAudioMap([_chapter(0, _p1, 1)], [_p1]);
          expect(
            map.displayRange(chapterPosition: 0, start: 999, end: 1010),
            isNull,
          );
        },
      );

      test(
        'a line holding both ends of a paragraph is highlighted and playable',
        () {
          final before = [
            for (var i = 1; i <= 8; i++)
              'Line $i keeps the boat close to the quiet shore.',
          ];
          final after = [
            for (var i = 9; i <= 16; i++)
              'Line $i follows the lantern across the silent bay.',
          ];
          const middle = 'The harbour bell rang twice before anyone moved.';
          final shown = [
            ...before,
            'Hold fast. Stay by me.',
            middle,
            ...after,
          ].join('\n');
          final narrated = [
            ...before,
            'Hold fast. $middle Stay by me.',
            ...after,
          ].join('\n');
          final map = PdfReadingAudioMap([_chapter(0, narrated, 1)], [shown]);

          for (final word in ['Hold', 'fast', 'harbour', 'Stay', 'me']) {
            final at = narrated.indexOf(word);
            final found = map.displayRange(
              chapterPosition: 0,
              start: at,
              end: at + word.length,
            );
            expect(found, isNotNull, reason: word);
            expect(
              shown.substring(found!.start, found.end).startsWith(word),
              isTrue,
              reason: word,
            );
          }
          for (final word in ['Hold', 'harbour', 'Stay']) {
            final anchor = map.playbackAnchor(
              0,
              character: shown.indexOf(word),
            );
            expect(anchor, isNotNull, reason: word);
            expect(
              narrated.substring(anchor!.scalarOffset).startsWith(word),
              isTrue,
              reason: word,
            );
          }
        },
      );
    },
    skip: ConverterCoreJson.available
        ? false
        : 'Provide an explicitly built converter-ffi library',
  );
}
