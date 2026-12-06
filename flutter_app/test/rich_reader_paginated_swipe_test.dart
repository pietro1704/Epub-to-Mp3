// READER-PAGINATED-SWIPE
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ReaderLayout> _pump(
  WidgetTester tester,
  ReaderLayout layout, {
  required List<String> events,
}) async {
  SharedPreferences.setMockInitialValues({'readerLayout': layout.rawValue});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  final paragraphs = List.generate(
    80,
    (i) =>
        'Frase número ${i + 1} do capítulo, com texto suficiente para quebrar linhas.',
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 500,
          child: RichReaderSurface(
            chapter: FulltextChapter(
              index: 0,
              text: paragraphs.join('\n'),
              html: paragraphs.map((p) => '<p>$p</p>').join(),
            ),
            settings: settings,
            background: Colors.white,
            foreground: Colors.black,
            bodyStyle: const TextStyle(fontSize: 16, fontFamily: 'Ahem'),
            headingStyle: const TextStyle(fontSize: 24, fontFamily: 'Ahem'),
            onCenterTap: () => events.add('center'),
            onNextChapter: () {
              events.add('next');
              return true;
            },
            onPreviousChapter: () {
              events.add('previous');
              return true;
            },
            // As in the app: the text is selectable (SelectionArea), which competes for drags.
            onPlayFromHere: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return layout;
}

double _offset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byKey(const ValueKey('rich-reader-viewport')),
        matching: find.byType(Scrollable),
      ),
    )
    .position
    .pixels;

void main() {
  // A8 parity (dd9aab403): in the paginated reader a sideways swipe did not turn the page on
  // the phone, only the edge tap did. The 16e turns the page on a swipe. The SelectionArea
  // touch recognizer (TapAndHorizontalDrag, eager on Android) won the drag arena.
  testWidgets("a sideways swipe turns the page in the paginated reader", (
    tester,
  ) async {
    // The A8 reports its own touch slop (8 px), unlike the test default (18).
    tester.view.gestureSettings = const ui.GestureSettings(
      physicalTouchSlop: 8,
    );
    addTearDown(tester.view.reset);
    final events = <String>[];
    await _pump(tester, ReaderLayout.paginated, events: events);
    expect(_offset(tester), 0);
    await tester.fling(
      find.byKey(const ValueKey("rich-reader-viewport")),
      const Offset(-200, 0),
      800,
    );
    await tester.pumpAndSettle();
    expect(_offset(tester), greaterThan(100));
    await tester.fling(
      find.byKey(const ValueKey("rich-reader-viewport")),
      const Offset(200, 0),
      800,
    );
    await tester.pumpAndSettle();
    expect(_offset(tester), 0);
    expect(events, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    "a slow long-press drag does not turn the page (it extends a selection)",
    (tester) async {
      final events = <String>[];
      await _pump(tester, ReaderLayout.paginated, events: events);
      final gesture = await tester.startGesture(const Offset(300, 200));
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.moveBy(const Offset(-200, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_offset(tester), 0);
      expect(events, isEmpty);
    },
  );

  testWidgets('a finger swipe in small steps, as on the A8, turns the page', (
    tester,
  ) async {
    tester.view.gestureSettings = const ui.GestureSettings(
      physicalTouchSlop: 8,
    );
    addTearDown(tester.view.reset);
    final events = <String>[];
    await _pump(tester, ReaderLayout.paginated, events: events);
    final gesture = await tester.startGesture(const Offset(350, 250));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 12));
      await gesture.moveBy(const Offset(-25, 0));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_offset(tester), greaterThan(100));
    expect(events, isEmpty);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
