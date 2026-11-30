// Android system font scale (0.8 on the SM-X620): flutter_html nests scaled
// paragraphs, and every page of the rich reader must still show whole lines.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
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

Future<void> _loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final bytes = File(
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  ).readAsBytesSync();
  await (FontLoader(
    'Roboto',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

void main() {
  setUpAll(_loadRoboto);
  // Two page heights that cut the last line on the tablet layout.
  for (final surfaceHeight in [1271.5, 1315.5]) {
    testWidgets('scaled system font shows whole lines (height $surfaceHeight)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1800, 2880);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
      final settings = MirrorAppSettings(await SharedPreferences.getInstance());
      final paragraphs = [
        for (var i = 0; i < 80; i++)
          [
            for (var k = 1; k <= 5; k++)
              'A menina observou o mapa da ilha na frase ${i * 5 + k}.',
          ].join(' '),
      ];
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(0.8)),
            child: child!,
          ),
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Align(
              alignment: Alignment.topCenter,
              child: RepaintBoundary(
                key: boundary,
                child: SizedBox(
                  width: 900,
                  height: surfaceHeight,
                  child: RichReaderSurface(
                    chapter: FulltextChapter(
                      index: 0,
                      text: paragraphs.join('\n'),
                      html:
                          '<h1>Parte 1</h1>${paragraphs.map((p) => '<p>$p</p>').join()}',
                    ),
                    settings: settings,
                    maxColumnWidth: settings.readerColumnWidth,
                    background: Colors.white,
                    foreground: Colors.black,
                    bodyStyle: const TextStyle(
                      fontSize: 14,
                      fontFamily: 'Roboto',
                      color: Colors.black,
                    ),
                    headingStyle: const TextStyle(
                      fontSize: 24,
                      fontFamily: 'Roboto',
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Measured boxes must be where the scaled text is painted: highlights,
      // page breaks and position restore all read them.
      final content = tester.renderObject<RenderBox>(
        find.byType(SizeChangedLayoutNotifier).last,
      );
      final geometry = ReaderDocumentGeometry.measure(
        content,
        paragraphs.join('\n'),
      );
      expect(
        geometry.fragments.map((f) => f.right).reduce(math.max),
        lessThanOrEqualTo(content.size.width),
      );
      for (var page = 0; page < 20; page++) {
        final rows = (await _inkRows(
          tester,
          boundary,
        )).where((y) => y < surfaceHeight - 28).toList();
        final heights = _lineHeights(rows);
        // A whole line of Latin text inks at least from x-height to baseline.
        final cut = heights.where((h) => h < 6).toList();
        expect(cut, isEmpty, reason: 'page $page shows a cut line');
        final controller = tester
            .widget<SingleChildScrollView>(
              find.byKey(const ValueKey('rich-reader-viewport')),
            )
            .controller!;
        final before = controller.offset;
        await tester.tapAt(const Offset(880, 200));
        await tester.pumpAndSettle();
        if (controller.offset == before) break;
      }
    });
  }
}
