// READER-CHAPTERED-SCROLL-PAGE-TURN: in per-chapter scrolling an edge tap must move one
// screen and a sideways swipe must go to the neighbouring chapter, while a vertical drag
// still scrolls. Before the fix an edge tap only toggled the chrome and a swipe did nothing.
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
  testWidgets(
    'an edge tap in per-chapter scrolling moves one screen, not the chrome',
    (tester) async {
      final events = <String>[];
      await _pump(tester, ReaderLayout.chapterScrolling, events: events);
      expect(_offset(tester), 0);
      await tester.tapAt(const Offset(390, 250));
      await tester.pumpAndSettle();
      expect(events, isNot(contains('center')));
      expect(_offset(tester), greaterThan(300));
      await tester.tapAt(const Offset(10, 250));
      await tester.pumpAndSettle();
      expect(_offset(tester), 0);
    },
  );

  testWidgets(
    'the middle tap still toggles the chrome in per-chapter scrolling',
    (tester) async {
      final events = <String>[];
      await _pump(tester, ReaderLayout.chapterScrolling, events: events);
      await tester.tapAt(const Offset(200, 250));
      await tester.pumpAndSettle();
      expect(events, ['center']);
      expect(_offset(tester), 0);
    },
  );

  testWidgets(
    'a sideways swipe goes to the neighbouring chapter and a vertical drag scrolls',
    (tester) async {
      final events = <String>[];
      await _pump(tester, ReaderLayout.chapterScrolling, events: events);
      await tester.fling(
        find.byKey(const ValueKey('rich-reader-viewport')),
        const Offset(-200, 0),
        800,
      );
      await tester.pumpAndSettle();
      expect(events, ['next']);
      expect(_offset(tester), 0);
      await tester.drag(
        find.byKey(const ValueKey('rich-reader-viewport')),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      expect(_offset(tester), greaterThan(100));
      expect(events, ['next']);
    },
  );

  testWidgets('continuous scrolling keeps the edge tap as a chrome toggle', (
    tester,
  ) async {
    final events = <String>[];
    await _pump(tester, ReaderLayout.scrolling, events: events);
    await tester.tapAt(const Offset(390, 250));
    await tester.pumpAndSettle();
    expect(events, ['center']);
    expect(_offset(tester), 0);
  });
}
