// Bottom-line cut (16e): a synthetic EPUB with space between paragraphs and short dashed
// dialogue lines. Same pixel check as rich_reader_whole_lines_test.
// Pietro: with the bars visible no text line may show cut at the top or the bottom of
// a page; a page shows only whole lines. The test renders every page of the rich
// reader and looks at the pixels: each line of ink must have its full height.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<List<int>> _inkRows(WidgetTester tester, GlobalKey boundary) async {
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = (await tester.runAsync(() => render.toImage()))!;
  final data = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final width = image.width;
  final rows = <int>[];
  for (var y = 0; y < image.height; y++) {
    var ink = false;
    for (var x = 0; x < width && !ink; x += 2) {
      final i = (y * width + x) * 4;
      // White background; any dark pixel is ink.
      if (data.getUint8(i) < 128) ink = true;
    }
    if (ink) rows.add(y);
  }
  return rows;
}

/// Heights of the runs of consecutive ink rows (one per text line).
List<int> _lineHeights(List<int> rows) {
  final heights = <int>[];
  var run = 0;
  for (var i = 0; i < rows.length; i++) {
    run++;
    if (i == rows.length - 1 || rows[i + 1] != rows[i] + 1) {
      heights.add(run);
      run = 0;
    }
  }
  return heights;
}

void main() {
  for (final surfaceHeight in [333.0, 359.0, 372.0, 401.0, 590.0]) {
    for (final lineHeight in [1.15, 1.6]) {
      testWidgets(
        'dialogue pages show whole lines only (surface $surfaceHeight, line height $lineHeight)',
        (tester) async {
          SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
          final settings = MirrorAppSettings(
            await SharedPreferences.getInstance(),
          );
          final paragraphs = [
            for (var i = 0; i < 40; i++)
              i % 3 == 0
                  ? 'Ela abriu a porta devagar e olhou para a rua vazia, pensando no que dizer ${i + 1}.'
                  : '\u2014 Sim, ${i + 1}.',
          ];
          final boundary = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                backgroundColor: Colors.white,
                body: Align(
                  alignment: Alignment.topCenter,
                  child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                      width: 400,
                      height: surfaceHeight,
                      child: RichReaderSurface(
                        chapter: FulltextChapter(
                          index: 0,
                          text: paragraphs.join('\n'),
                          html: paragraphs.map((p) => '<p>$p</p>').join(),
                          css: 'p { margin: 0 0 1em 0; }',
                        ),
                        settings: settings,
                        background: Colors.white,
                        foreground: Colors.black,
                        bodyStyle: TextStyle(
                          fontSize: 16,
                          height: lineHeight,
                          fontFamily: 'Ahem',
                          color: Colors.black,
                        ),
                        headingStyle: const TextStyle(
                          fontSize: 24,
                          fontFamily: 'Ahem',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          var pages = 0;
          for (var page = 0; page < 60; page++) {
            final rows = (await _inkRows(
              tester,
              boundary,
            )).where((y) => y < surfaceHeight - 28).toList();
            final heights = _lineHeights(rows);
            expect(heights, isNotEmpty, reason: 'page $page is blank');
            final whole = heights.reduce((a, b) => a > b ? a : b);
            expect(
              heights.where((h) => h != whole),
              isEmpty,
              reason:
                  'page $page has a line drawn cut: ink run heights $heights',
            );
            pages++;
            final controller = tester
                .widget<SingleChildScrollView>(
                  find.byKey(const ValueKey('rich-reader-viewport')),
                )
                .controller!;
            final before = controller.offset;
            await tester.tapAt(const Offset(560, 100));
            await tester.pumpAndSettle();
            if (controller.offset == before) break;
          }
          expect(pages, greaterThan(3));
        },
      );
    }
  }
}
