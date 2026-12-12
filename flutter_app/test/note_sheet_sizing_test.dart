import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/note_sheet_sizing.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// FOOTNOTE-SHEET-FIT-CONTENT, mirroring the 16e: the note sheet is as tall as its text,
// capped at 60 % of the screen, and only a note elsewhere in the book offers a jump.
final _longNote = List.filled(300, 'A long note sentence.').join(' ');

const _text =
    'Inline one and endnote two and the table.\nA short inline note.\nTable of invented values.';

EbookFulltext _book() => EbookFulltext.fromJson({
  'jobId': 'j',
  'bookTitle': 'B',
  'bookAuthor': 'A',
  'chapters': [
    {
      'index': 0,
      'name': 'One',
      'text': _text,
      'html': '<p>Inline <a href="#n1">one</a> and endnote <a href="ch2.xhtml#long">two</a> and <a href="#t">the table</a>.</p><p id="n1">A short inline note.</p><p id="t">Table of invented values.</p>',
      'sourcePath': 'OEBPS/ch1.xhtml',
      'noteLinks': ['#n1', 'ch2.xhtml#long'],
      'anchors': {
        'n1': _text.indexOf('A short'),
        't': _text.indexOf('Table of'),
      },
    },
    {
      'index': 1,
      'name': 'Two',
      'text': 'Heading.\n$_longNote',
      'sourcePath': 'OEBPS/ch2.xhtml',
      'anchors': {'long': 9},
    },
  ],
});

Future<void> _pump(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await t.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Scaffold(body: InstantReaderView(fulltext: _book())),
        ),
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 200));
}

Future<void> _tapWord(WidgetTester t, String word) async {
  final rich = find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().contains(word),
  );
  final box = t.renderObject<RenderBox>(rich.first);
  final text = (t.widget(rich.first) as RichText).text.toPlainText();
  final start = text.indexOf(word);
  final rects = (box as dynamic).getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + word.length),
  ) as List<TextBox>;
  await t.tapAt(box.localToGlobal(rects.first.toRect().center));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  const go = ValueKey('reader-link-preview-go');
  const sheet = ValueKey('reader-note-sheet');

  test('the jump exists only for a note in another chapter', () {
    expect(
      noteShowsJump(originPosition: 0, targetPosition: 0, targetIsNote: true),
      isFalse,
    );
    expect(
      noteShowsJump(originPosition: 0, targetPosition: 0, targetIsNote: false),
      isTrue,
    );
    expect(
      noteShowsJump(originPosition: 0, targetPosition: 1, targetIsNote: true),
      isTrue,
    );
  });

  test('a note link is read from the parser list, percent-decoded', () {
    final chapter = FulltextChapter(
      index: 0,
      text: 'x',
      noteLinks: const ['b.xhtml#café', '#n1'],
    );
    expect(linkLeadsToNote(chapter, 'b.xhtml#caf%C3%A9'), isTrue);
    expect(linkLeadsToNote(chapter, ' #n1 '), isTrue);
    expect(linkLeadsToNote(chapter, '#t'), isFalse);
    expect(
      linkLeadsToNote(FulltextChapter(index: 0, text: 'x'), '#n1'),
      isFalse,
    );
    expect(linkLeadsToNote(chapter, null), isFalse);
  });

  test('the cap is 60 percent of the screen', () {
    expect(noteSheetMaxHeight(800), 480);
    expect(noteSheetMaxHeight(300), 180);
  });

  test('the note text runs from its anchor to the next anchor', () {
    final chapter = FulltextChapter(
      index: 0,
      text: 'Lead. First note. Second note.',
      anchors: const {'a': 6, 'b': 18},
    );
    expect(notePreviewText(chapter, 6), 'First note.');
    expect(notePreviewText(chapter, 18), 'Second note.');
    expect(notePreviewText(chapter, null), startsWith('Lead.'));
  });

  testWidgets('a one-line inline note opens a small sheet without a jump', (
    t,
  ) async {
    await _pump(t);
    await _tapWord(t, 'one');
    expect(find.textContaining('short inline note'), findsWidgets);
    expect(find.byKey(go), findsNothing);
    expect(t.getSize(find.byKey(sheet)).height, lessThan(800 * 0.3));
  });

  testWidgets('a same-chapter cross-reference keeps the jump', (t) async {
    await _pump(t);
    await _tapWord(t, 'the table');
    expect(find.textContaining('Table of invented'), findsWidgets);
    expect(find.byKey(go), findsOneWidget);
  });

  testWidgets(
    'a long note elsewhere caps at 60 percent, scrolls and keeps the jump',
    (t) async {
      await _pump(t);
      await _tapWord(t, 'two');
      expect(find.byKey(go), findsOneWidget);
      expect(t.getSize(find.byKey(sheet)).height, lessThanOrEqualTo(480));
      expect(t.getSize(find.byKey(sheet)).height, greaterThan(800 * 0.5));
      expect(
        find.descendant(
          of: find.byKey(sheet),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    },
  );
}
