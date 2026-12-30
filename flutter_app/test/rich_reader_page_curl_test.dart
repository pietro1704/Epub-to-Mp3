// READER-PAGE-CURL

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/page_curl.dart';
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

final _curl = find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is PageCurlPainter,
);

void main() {
  testWidgets('the page follows the finger and completes past the middle', (
    tester,
  ) async {
    await _pump(tester, ReaderLayout.paginated, events: []);
    final gesture = await tester.startGesture(const Offset(380, 250));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_curl, findsOneWidget);
    final first = (tester.widget<CustomPaint>(_curl).painter! as PageCurlPainter)
        .curl
        .foldX;
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final second = (tester.widget<CustomPaint>(_curl).painter! as PageCurlPainter)
        .curl
        .foldX;
    expect(second, lessThan(first));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_curl, findsNothing);
    expect(_offset(tester), greaterThan(100));
  });

  testWidgets('a released page lands within 180 ms (SLOW-PAGE-TURN)', (
    tester,
  ) async {
    await _pump(tester, ReaderLayout.paginated, events: []);
    final gesture = await tester.startGesture(const Offset(380, 250));
    for (var i = 0; i < 7; i++) {
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_curl, findsOneWidget);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pump();
    expect(_curl, findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('letting go before the middle lays the page back', (tester) async {
    await _pump(tester, ReaderLayout.paginated, events: []);
    final gesture = await tester.startGesture(const Offset(380, 250));
    for (var i = 0; i < 3; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_curl, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_curl, findsNothing);
    expect(_offset(tester), 0);
  });

  testWidgets('dragging right turns back and follows the finger', (tester) async {
    await _pump(tester, ReaderLayout.paginated, events: []);
    await tester.fling(
      find.byKey(const ValueKey('rich-reader-viewport')),
      const Offset(-300, 0),
      2000,
    );
    await tester.pumpAndSettle();
    final turned = _offset(tester);
    expect(turned, greaterThan(100));
    final gesture = await tester.startGesture(const Offset(20, 250));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_curl, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_offset(tester), lessThan(turned));
  });
}
