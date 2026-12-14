// The continuous reader stacks the chapters of the planner's window in one scroll, keeps the
// reading position when the window moves, and reports the chapter/offset under the top edge.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/continuous_reader_surface.dart';
import 'package:flutter_app/features/reader/reader_scroll_planner.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stand-in for the shared model: window of one chapter each side, linear heights.
Future<String?> _fake(String request) async {
  final r = jsonDecode(request) as Map;
  double h(List heights, int i) => (heights[i] as num?)?.toDouble() ?? (r['estimate'] as num).toDouble();
  switch (r['op']) {
    case 'plan_window':
      final c = (r['position'] as Map)['chapter'] as int;
      final n = r['chapterCount'] as int;
      return jsonEncode({'window': {'first': c == 0 ? 0 : c - 1, 'last': c + 1 >= n ? n - 1 : c + 1}});
    case 'resolve':
      final w = r['window'] as Map;
      var offset = (r['windowOffset'] as num).toDouble();
      for (var i = w['first'] as int; i <= (w['last'] as int); i++) {
        final height = h(r['heights'] as List, i);
        if (offset < height || i == w['last']) {
          return jsonEncode({'position': {'chapter': i, 'offset': offset}});
        }
        offset -= height;
      }
      return null;
    case 'window_offset':
      final w = r['window'] as Map;
      final p = r['position'] as Map;
      var total = 0.0;
      for (var i = w['first'] as int; i < (p['chapter'] as int); i++) {
        total += h(r['heights'] as List, i);
      }
      return jsonEncode({'windowOffset': total + (p['offset'] as num).toDouble()});
    case 'follow':
      final w = r['window'] as Map;
      final p = r['playing'] as Map;
      if (r['userScrolledRecently'] == true) return jsonEncode({'action': 'hold'});
      final heights = r['heights'] as List;
      final chapter = p['chapter'] as int;
      final line = (p['offset'] as num).toDouble();
      final top = (r['windowOffset'] as num).toDouble();
      if (chapter >= (w['first'] as int) && chapter <= (w['last'] as int)) {
        var above = 0.0;
        for (var i = w['first'] as int; i < chapter; i++) {
          above += h(heights, i);
        }
        final at = above + line;
        if (at >= top && at <= top + 0.9 * (r['viewport'] as num)) return jsonEncode({'action': 'hold'});
        return jsonEncode({'action': 'scroll_to', 'window': w, 'windowOffset': at - (r['viewport'] as num) / 3, 'position': p});
      }
      final first = chapter == 0 ? 0 : chapter - 1;
      final last = chapter + 1;
      return jsonEncode({
        'action': 'scroll_to',
        'window': {'first': first, 'last': last},
        'windowOffset': (chapter - first) * 500.0 + line - (r['viewport'] as num) / 3,
        'position': p,
      });
  }
  return null;
}

void main() {
  testWidgets('mounts the window, anchors the position and re-anchors when the window moves', (tester) async {
    final positions = <ReaderScrollPosition>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 600,
          child: ContinuousReaderSurface(
            chapterCount: 6,
            initial: const ReaderScrollPosition(chapter: 2, offset: 0),
            planner: ReaderScrollPlanner(_fake),
            estimate: 500,
            onPosition: positions.add,
            chapterBuilder: (context, i) => SizedBox(height: 500, child: Text('chapter $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final controller = tester
        .widget<SingleChildScrollView>(find.byKey(const ValueKey('continuous-viewport')))
        .controller!;
    expect([for (var i = 0; i < 6; i++) if (find.byKey(ValueKey('continuous-chapter-$i')).evaluate().isNotEmpty) i], [1, 2, 3]);
    expect(controller.offset, 500);

    controller.jumpTo(1200);
    await tester.pumpAndSettle();
    expect(positions.last, const ReaderScrollPosition(chapter: 3, offset: 200));
    expect([for (var i = 0; i < 6; i++) if (find.byKey(ValueKey('continuous-chapter-$i')).evaluate().isNotEmpty) i], [2, 3, 4]);
    expect(controller.offset, 700, reason: 'the same text stays under the top edge');
  });

  testWidgets('the controller jumps to a chapter position in a window around it', (tester) async {
    final controller = ContinuousReaderController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 600,
          child: ContinuousReaderSurface(
            chapterCount: 6,
            initial: const ReaderScrollPosition(chapter: 0, offset: 0),
            controller: controller,
            planner: ReaderScrollPlanner(_fake),
            estimate: 500,
            chapterBuilder: (context, i) => SizedBox(height: 500, child: Text('chapter $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.jumpTo(const ReaderScrollPosition(chapter: 4, offset: 100));
    await tester.pumpAndSettle();
    final scroll = tester.widget<SingleChildScrollView>(find.byKey(const ValueKey('continuous-viewport')));
    expect(find.byKey(const ValueKey('continuous-chapter-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('continuous-chapter-0')), findsNothing);
    expect(scroll.controller!.offset, 600, reason: 'chapter 3 above, then 100 into chapter 4');
  });

  testWidgets('follow mounts the playing chapter and scrolls its line into view', (tester) async {
    final controller = ContinuousReaderController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 600,
          child: ContinuousReaderSurface(
            chapterCount: 6,
            initial: const ReaderScrollPosition(chapter: 0, offset: 0),
            controller: controller,
            planner: ReaderScrollPlanner(_fake),
            estimate: 500,
            chapterBuilder: (context, i) => SizedBox(height: 500, child: Text('chapter $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.follow(const ReaderScrollPosition(chapter: 3, offset: 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('continuous-chapter-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('continuous-chapter-0')), findsNothing);
    // The playing line (100 into chapter 3) sits a third of the viewport (200) from the top.
    expect(tester.getTopLeft(find.byKey(const ValueKey('continuous-chapter-3'))).dy + 100, 200);
  });

  testWidgets('follow holds after the reader scrolled by hand', (tester) async {
    final controller = ContinuousReaderController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 600,
          child: ContinuousReaderSurface(
            chapterCount: 6,
            initial: const ReaderScrollPosition(chapter: 0, offset: 0),
            controller: controller,
            planner: ReaderScrollPlanner(_fake),
            estimate: 500,
            chapterBuilder: (context, i) => SizedBox(height: 500, child: Text('chapter $i')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const ValueKey('continuous-viewport')), const Offset(0, -100));
    await tester.pumpAndSettle();
    controller.follow(const ReaderScrollPosition(chapter: 3, offset: 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('continuous-chapter-3')), findsNothing);
  });

  group('a sideways swipe goes to the next or previous chapter', () {
    Future<(List<ReaderScrollPosition>, ScrollController)> pump(
      WidgetTester tester,
      int chapter,
    ) async {
      final positions = <ReaderScrollPosition>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            height: 600,
            child: ContinuousReaderSurface(
              chapterCount: 6,
              initial: ReaderScrollPosition(chapter: chapter, offset: 0),
              planner: ReaderScrollPlanner(_fake),
              estimate: 500,
              onPosition: positions.add,
              chapterBuilder: (context, i) =>
                  SizedBox(height: 500, child: Text('chapter $i')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controller = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('continuous-viewport')),
          )
          .controller!;
      return (positions, controller);
    }

    testWidgets('left goes forward and only the scroll position changes', (
      tester,
    ) async {
      final (positions, _) = await pump(tester, 2);
      await tester.fling(
        find.byKey(const ValueKey('continuous-viewport')),
        const Offset(-300, 0),
        1500,
      );
      await tester.pumpAndSettle();
      expect(positions.last.chapter, 3);
      expect(positions.last.offset, 0);
    });

    testWidgets('right goes back, and stops at the first chapter', (
      tester,
    ) async {
      final (positions, _) = await pump(tester, 2);
      await tester.fling(
        find.byKey(const ValueKey('continuous-viewport')),
        const Offset(300, 0),
        1500,
      );
      await tester.pumpAndSettle();
      expect(positions.last.chapter, 1);
      final (first, _) = await pump(tester, 0);
      await tester.fling(
        find.byKey(const ValueKey('continuous-viewport')),
        const Offset(300, 0),
        1500,
      );
      await tester.pumpAndSettle();
      expect(first.where((p) => p.chapter < 0), isEmpty);
      expect(first.isEmpty || first.last.chapter == 0, isTrue);
    });
  });
}
