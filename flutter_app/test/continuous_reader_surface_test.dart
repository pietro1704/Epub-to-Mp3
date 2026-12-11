// The continuous reader stacks the chapters of the planner's window in one scroll, keeps the
// reading position when the window moves, and reports the chapter/offset under the top edge.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/continuous_reader_surface.dart';
import 'package:flutter_app/services/reader/reader_scroll_planner.dart';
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
}
