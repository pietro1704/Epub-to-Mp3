// G3: the plain-text reader (chapters without HTML) offers "Play from here" on a selection in every
// layout, like the rich reader and the iPhone 16e, and starts exactly at the selected word.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/reader/continuous_book_body.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_view.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

// The whole-book layout needs a scroll plan; the planning rules are converter-core's.
class _PlanningCore extends FakeConverterCoreJson {
  @override
  Map<String, dynamic>? readerScrollPlan(Map<String, dynamic> request) =>
      switch (request['op']) {
        'plan_window' => {
          'window': {'first': 0, 'last': (request['chapterCount'] as int) - 1},
        },
        'resolve' => {
          'position': {'chapter': 0, 'offset': request['windowOffset']},
        },
        'window_offset' => {'windowOffset': 0.0},
        _ => {'action': 'hold'},
      };
}

Future<void> _pump(WidgetTester tester, String layout, Widget child) async {
  SharedPreferences.setMockInitialValues({'readerLayout': layout});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The render object that laid out the text holding [snippet], whatever widget drew it.
RenderBox _textBox(WidgetTester tester, String snippet) {
  RenderBox? find_(RenderObject node) {
    if (node is RenderParagraph || node is RenderEditable) {
      return node as RenderBox;
    }
    RenderBox? found;
    node.visitChildren((child) => found ??= find_(child));
    return found;
  }

  return find_(
    tester.renderObject(
      find.textContaining(snippet, findRichText: true).first,
    ),
  )!;
}

String _shown(RenderBox box) => box is RenderParagraph
    ? box.text.toPlainText()
    : (box as RenderEditable).text!.toPlainText();

Future<void> _longPressWord(
  WidgetTester tester,
  String snippet,
  String word,
) async {
  final box = _textBox(tester, snippet);
  final start = _shown(box).indexOf(word);
  final selection = TextSelection(
    baseOffset: start,
    extentOffset: start + word.length,
  );
  final boxes = box is RenderParagraph
      ? box.getBoxesForSelection(selection)
      : (box as RenderEditable).getBoxesForSelection(selection);
  await tester.longPressAt(box.localToGlobal(boxes.first.toRect().center));
  await tester.pumpAndSettle();
}

Future<void> _playFromHere(
  WidgetTester tester,
  String snippet,
  String word,
) async {
  await _longPressWord(tester, snippet, word);
  await tester.tap(find.text('Play from here'));
  await tester.pumpAndSettle();
}

// Two emoji (two UTF-16 units each) and two wrapped CRLF lines: the spans below are what
// converter-core returns, in Unicode scalars, with each wrap written as one space.
const _text = '🎉🎉 Start here.\r\nHello\r\nbrave world.';
const _spans = [
  SentenceSpan(id: '0:0', text: '🎉🎉 Start here.', startChar: 0, endChar: 14),
  SentenceSpan(id: '0:1', text: 'Hello brave world.', startChar: 16, endChar: 35),
];

ReaderView _reader(
  String text,
  List<SentenceSpan> spans, {
  ValueChanged<int>? play,
}) => ReaderView(
  chapter: FulltextChapter(index: 0, text: text),
  spans: spans,
  onPlayFromHere: play,
);

void main() {
  tearDown(() => ConverterCoreJson.shared = null);

  for (final layout in ['paginated', 'chapterScrolling']) {
    testWidgets('$layout: Play from here starts at the selected word', (
      tester,
    ) async {
      int? offset;
      await _pump(
        tester,
        layout,
        _reader(_text, _spans, play: (value) => offset = value),
      );
      await _playFromHere(tester, 'Hello brave', 'world');

      expect(offset, _text.indexOf('world'));
      expect(find.text('Play from here'), findsNothing);
      expect(
        (_textBox(tester, 'Hello brave') as RenderParagraph).selections,
        isEmpty,
      );
    });

    testWidgets('$layout: blanks before the first sentence are counted', (
      tester,
    ) async {
      const text = '\n\nTitle words here.';
      int? offset;
      await _pump(
        tester,
        layout,
        _reader(text, const [
          SentenceSpan(
            id: '0:0',
            text: 'Title words here.',
            startChar: 0,
            endChar: 19,
          ),
        ], play: (value) => offset = value),
      );
      await _playFromHere(tester, 'Title words', 'here');

      expect(offset, text.indexOf('here'));
    });
  }

  testWidgets('paginated: a sentence split across pages keeps its offsets', (
    tester,
  ) async {
    final words = [for (var i = 100; i < 160; i++) 'word$i'];
    final text = words.join('\r\n');
    int? offset;
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 300);
    await _pump(
      tester,
      'paginated',
      _reader(text, [
        SentenceSpan(
          id: '0:0',
          text: words.join(' '),
          startChar: 0,
          endChar: text.length,
        ),
      ], play: (value) => offset = value),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final shown = _shown(_textBox(tester, 'word1'));
    expect(shown, isNot(contains('word100')));
    final word = RegExp(r'word\d{3}').firstMatch(shown.substring(3))!.group(0)!;
    await _playFromHere(tester, word, word);

    expect(offset, text.indexOf(word));
  });

  testWidgets('paginated: a word under a page-turn zone can still be selected', (
    tester,
  ) async {
    int? offset;
    await _pump(
      tester,
      'paginated',
      _reader(_text, _spans, play: (value) => offset = value),
    );
    await _playFromHere(tester, 'Hello brave', 'Hello');

    expect(offset, _text.indexOf('Hello'));
  });

  testWidgets('offering Play from here does not rewrap the sentence', (
    tester,
  ) async {
    const text = 'alpha bravo delta gamma';
    const spans = [
      SentenceSpan(id: '0:0', text: text, startChar: 0, endChar: 23),
    ];
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    await _pump(tester, 'chapterScrolling', _reader(text, spans));
    final wide = _textBox(tester, text);
    final oneLine = wide.size.height;
    // Exactly as wide as the sentence on one line.
    tester.view.physicalSize = Size(
      1200 - wide.size.width + wide.getMaxIntrinsicWidth(double.infinity),
      800,
    );
    await tester.pumpAndSettle();
    expect(_textBox(tester, text).size.height, oneLine);

    await _pump(tester, 'chapterScrolling', _reader(text, spans, play: (_) {}));

    expect(_textBox(tester, text).size.height, oneLine);
  });

  testWidgets('the selectable page still turns on swipes and edge taps', (
    tester,
  ) async {
    var turns = 0;
    final jumps = <String>[];
    await _pump(
      tester,
      'paginated',
      ReaderView(
        chapter: FulltextChapter(index: 0, text: _text),
        spans: _spans,
        onPlayFromHere: (_) {},
        onJumpToSentence: (span) => jumps.add(span.id),
        onAdvanceChapter: () => ++turns > 0,
      ),
    );
    final box = _textBox(tester, 'Hello brave');
    final onText = box.localToGlobal(Offset(box.size.width / 2, 8));
    await tester.tapAt(onText);
    await tester.pumpAndSettle();
    expect(jumps, ['0:1']);

    // The right page-turn zone, level with the sentence.
    await tester.tapAt(Offset(780, onText.dy));
    await tester.pumpAndSettle();
    expect(turns, 1);

    await tester.flingFrom(onText, const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(turns, 2);
    expect(jumps, ['0:1']);
  });

  testWidgets('whole-book scrolling: a swipe over plain text changes chapter', (
    tester,
  ) async {
    ConverterCoreJson.shared = _PlanningCore();
    final chapters = <int>[];
    final settings = await () async {
      SharedPreferences.setMockInitialValues({'readerLayout': 'scrolling'});
      return MirrorAppSettings(await SharedPreferences.getInstance());
    }();
    await _pump(
      tester,
      'scrolling',
      ContinuousBookBody(
        fulltext: EbookFulltext(
          jobId: 'job',
          chapters: [
            for (var i = 0; i < 2; i++)
              FulltextChapter(index: i, text: 'Plain chapter $i words.'),
          ],
        ),
        initialChapter: 0,
        initialScalar: 0,
        settings: settings,
        background: Colors.white,
        foreground: Colors.black,
        bodyStyle: const TextStyle(fontSize: 18, height: 1.5),
        headingStyle: const TextStyle(fontSize: 22),
        fallback: const Text('per-chapter reader'),
        onPosition: (chapter, _) => chapters.add(chapter),
        onPlayFromHere: (_, _) {},
      ),
    );
    final box = _textBox(tester, 'chapter 0');
    await tester.flingFrom(
      box.localToGlobal(Offset(100, 8)),
      const Offset(-300, 0),
      1500,
    );
    await tester.pumpAndSettle();

    expect(chapters, contains(1));
  });

  testWidgets('without listening there is nothing to select', (tester) async {
    await _pump(tester, 'paginated', _reader(_text, _spans));
    await _longPressWord(tester, 'Hello brave', 'world');

    expect(find.text('Play from here'), findsNothing);
  });

  testWidgets('whole-book scrolling: plain and rich chapters start listening', (
    tester,
  ) async {
    ConverterCoreJson.shared = _PlanningCore();
    const plain = '🎉 Opening line.\nSecond plain words.';
    const rich = 'Rich chapter words.';
    final started = <ReaderListeningPosition>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      'scrolling',
      InstantReaderView(
        fulltext: EbookFulltext(
          jobId: 'job',
          chapters: [
            FulltextChapter(index: 0, text: plain),
            FulltextChapter(index: 1, text: rich, html: '<p>$rich</p>'),
          ],
        ),
        onListenFrom: (position) async => started.add(position),
      ),
    );
    await _playFromHere(tester, 'Second plain', 'plain');
    await _playFromHere(tester, 'Rich chapter', 'chapter');

    expect(
      [for (final at in started) (at.chapterIndex, at.textOffset)],
      [
        (0, plain.substring(0, plain.indexOf('plain')).runes.length),
        (1, rich.indexOf('chapter')),
      ],
    );
  });
}
