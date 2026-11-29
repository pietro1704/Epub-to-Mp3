import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

// Timing harness for a 300-page synthetic text PDF (CLEANUP-PLAN step 5). Runs only with
// PDFIUM_PATH and PDF_TIMING_FILE set; the bounds are generous guards, the printed
// numbers are the measurement. Linux 2026-11-29: open 221 ms, render 1-20 ms/page,
// text of all 300 pages 246 ms, so PDFium is not the page-turn bottleneck.
void main() {
  final file = Platform.environment['PDF_TIMING_FILE'];
  final ready =
      file != null &&
      File(file).existsSync() &&
      Platform.environment['PDFIUM_PATH'] != null;
  test(
    'open, page render and text stay fast on a long PDF',
    () async {
      pdfrxInitialize(tmpPath: Directory.systemTemp.path);
      final clock = Stopwatch()..start();
      final doc = await PdfDocument.openFile(file!);
      final open = clock.elapsedMilliseconds;
      expect(doc.pages.length, greaterThan(100));
      var slowest = 0;
      for (final n in [1, 2, 3, doc.pages.length ~/ 2, doc.pages.length]) {
        clock.reset();
        final image = await doc.pages[n - 1].render(
          fullWidth: 800,
          fullHeight: 1100,
        );
        image?.dispose();
        if (clock.elapsedMilliseconds > slowest) {
          slowest = clock.elapsedMilliseconds;
        }
      }
      clock.reset();
      for (final page in doc.pages) {
        await page.loadText();
      }
      final allText = clock.elapsedMilliseconds;
      // ignore: avoid_print
      print(
        'TIMING open=$open ms slowestRender=$slowest ms allText=$allText ms',
      );
      expect(open, lessThan(5000));
      expect(slowest, lessThan(2000));
      expect(allText, lessThan(15000));
      await doc.dispose();
    },
    skip: ready ? false : 'set PDFIUM_PATH and PDF_TIMING_FILE',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
