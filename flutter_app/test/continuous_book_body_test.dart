// The whole-book body: chapters of the planner's window as embedded rich surfaces, reading
// positions reported as (chapter, scalar text offset), and the per-chapter reader kept where the
// shared planner is not available.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/reader/reader_scroll_planner.dart';
import 'package:flutter_app/features/reader/continuous_book_body.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String?> _fake(String request) async {
  final r = jsonDecode(request) as Map;
  double h(int i) => ((r['heights'] as List)[i] as num?)?.toDouble() ?? (r['estimate'] as num).toDouble();
  switch (r['op']) {
    case 'plan_window':
      final c = (r['position'] as Map)['chapter'] as int;
      final n = r['chapterCount'] as int;
      return jsonEncode({'window': {'first': c == 0 ? 0 : c - 1, 'last': c + 1 >= n ? n - 1 : c + 1}});
    case 'resolve':
      final w = r['window'] as Map;
      var offset = (r['windowOffset'] as num).toDouble();
      for (var i = w['first'] as int; i <= (w['last'] as int); i++) {
        if (offset < h(i) || i == w['last']) {
          return jsonEncode({'position': {'chapter': i, 'offset': offset}});
        }
        offset -= h(i);
      }
      return null;
    case 'window_offset':
      final w = r['window'] as Map;
      final p = r['position'] as Map;
      var total = 0.0;
      for (var i = w['first'] as int; i < (p['chapter'] as int); i++) {
        total += h(i);
      }
      return jsonEncode({'windowOffset': total + (p['offset'] as num).toDouble()});
    case 'follow':
      final w = r['window'] as Map;
      final p = r['playing'] as Map;
      if (r['userScrolledRecently'] == true) return jsonEncode({'action': 'hold'});
      var above = 0.0;
      for (var i = w['first'] as int; i < (p['chapter'] as int); i++) {
        above += h(i);
      }
      final line = above + (p['offset'] as num).toDouble();
      final top = (r['windowOffset'] as num).toDouble();
      if (line >= top && line <= top + 0.9 * (r['viewport'] as num)) return jsonEncode({'action': 'hold'});
      return jsonEncode({
        'action': 'scroll_to',
        'window': w,
        'windowOffset': line - (r['viewport'] as num) / 3,
        'position': p,
      });
  }
  return null;
}

EbookFulltext _book() => EbookFulltext(
  jobId: 'book',
  chapters: [
    for (var c = 0; c < 4; c++)
      FulltextChapter(
        index: c,
        text: List.generate(40, (i) => 'Capítulo $c frase ${i + 1} do livro.').join('\n'),
        html: List.generate(40, (i) => '<p>Capítulo $c frase ${i + 1} do livro.</p>').join(),
      ),
  ],
);

Future<Widget> _body(
  ReaderScrollPlanner planner,
  List<(int, int?)> reported, {
  TextRange? narration,
}) async {
  SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 600,
        height: 500,
        child: ContinuousBookBody(
          fulltext: _book(),
          initialChapter: 1,
          initialScalar: 0,
          planner: planner,
          settings: settings,
          background: Colors.white,
          foreground: Colors.black,
          bodyStyle: const TextStyle(fontSize: 18, height: 1.5),
          headingStyle: const TextStyle(fontSize: 22),
          onPosition: (chapter, scalar) => reported.add((chapter, scalar)),
          fallback: const Text('per-chapter reader'),
          narrationChapter: narration == null ? null : 1,
          narrationRange: narration,
          followNarration: true,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('mounts the planner window as embedded surfaces and reports text offsets', (tester) async {
    final reported = <(int, int?)>[];
    await tester.pumpWidget(await _body(ReaderScrollPlanner(_fake), reported));
    await tester.pumpAndSettle();
    expect(find.text('per-chapter reader'), findsNothing);
    expect(find.byType(RichReaderSurface), findsNWidgets(3));
    final controller = tester
        .widget<SingleChildScrollView>(find.byKey(const ValueKey('continuous-viewport')))
        .controller!;
    controller.jumpTo(controller.offset + 300);
    await tester.pumpAndSettle();
    expect(reported, isNotEmpty);
    expect(reported.last.$2, isNotNull);
    expect(reported.last.$2!, greaterThan(0));
  });

  testWidgets('keeps the per-chapter reader when the shared planner is unavailable', (tester) async {
    await tester.pumpWidget(await _body(ReaderScrollPlanner((_) async => null), []));
    await tester.pumpAndSettle();
    expect(find.text('per-chapter reader'), findsOneWidget);
    expect(find.byType(RichReaderSurface), findsNothing);
  });

  testWidgets('follow narration scrolls to the spoken text and paints it', (tester) async {
    final planner = ReaderScrollPlanner(_fake);
    await tester.pumpWidget(await _body(planner, []));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<SingleChildScrollView>(find.byKey(const ValueKey('continuous-viewport')))
        .controller!;
    final before = controller.offset;
    final text = _book().chapters[1].text;
    final start = text.indexOf('frase 38 do');
    await tester.pumpWidget(
      await _body(planner, [], narration: TextRange(start: start, end: start + 20)),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(before));
    final highlighted = tester
        .widgetList<RichReaderSurface>(find.byType(RichReaderSurface))
        .where((surface) => surface.highlight != null);
    expect(highlighted, hasLength(1));
  });
}
