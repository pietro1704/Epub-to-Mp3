import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/reader_opening_chapter.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';

import 'support/fake_converter_core_json.dart';

// READING-POSITION-LOST-ON-RETURN (Pietro 2026-12-07): coming back to a book sometimes opened its
// first chapter. The reader opened the chapter of the listening resume (the audio queue index)
// whenever there was one, and ignored where the reading had stopped.
/// Characters per chapter where only [first] and later chapters are long enough to open on.
List<int> _chars(int count, {int first = 0}) => [
  for (var i = 0; i < count; i++) i < first ? 100 : 1500,
];

EbookFulltext _book([int chapters = 4]) => EbookFulltext.fromJson({
  'jobId': 'position-job',
  'bookTitle': 'Livro',
  'chapters': [
    for (var i = 0; i < chapters; i++)
      {
        'index': i,
        'name': 'Capitulo ${i + 1}',
        'text': 'Texto unico do capitulo numero ${i + 1} para o leitor.',
      },
  ],
});

Widget _reader(
  SharedPreferences prefs, {
  int initialChapterIndex = 0,
  EbookFulltext? fulltext,
}) => ProviderScope(
  overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: const MediaQueryData(size: Size(400, 800)),
      child: SizedBox(
        width: 400,
        height: 800,
        child: Scaffold(
          body: InstantReaderView(
            fulltext: fulltext ?? _book(),
            bookId: 'b1',
            initialChapterIndex: initialChapterIndex,
          ),
        ),
      ),
    ),
  ),
);

Future<SharedPreferences> _prefs(Map<String, Object> seed) async {
  SharedPreferences.setMockInitialValues(seed);
  return SharedPreferences.getInstance();
}

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

void main() {
  // Sentences and follow-narration page turns come from converter-core.
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  group('opening chapter', () {
    test('where the reading stopped wins over the listening resume', () {
      expect(
        readerOpeningChapter(
          savedChapter: 2,
          initialChapterIndex: 1,
          chapterChars: _chars(4, first: 0),
        ),
        2,
      );
    });

    test('a book never read opens where the listening is, else its first readable chapter', () {
      expect(
        readerOpeningChapter(
          savedChapter: null,
          initialChapterIndex: 3,
          chapterChars: _chars(4, first: 1),
        ),
        3,
      );
      expect(
        readerOpeningChapter(
          savedChapter: null,
          initialChapterIndex: 0,
          chapterChars: _chars(4, first: 1),
        ),
        1,
      );
    });

    test('a short preface does not take the opening of a never-read book', () {
      // Chapter 0 has 100 characters, chapter 1 has 1500: the shared 1000-character rule.
      expect(
        readerOpeningChapter(
          savedChapter: null,
          initialChapterIndex: 0,
          chapterChars: [100, 1500, 1500],
        ),
        1,
      );
    });

    test('a saved chapter zero still wins over the listening resume', () {
      expect(
        readerOpeningChapter(
          savedChapter: 0,
          initialChapterIndex: 3,
          chapterChars: _chars(4, first: 1),
        ),
        0,
      );
    });

    test('a core without the rule still opens inside the book', () {
      ConverterCoreJson.shared = null;
      expect(
        readerOpeningChapter(
          savedChapter: 30,
          initialChapterIndex: 0,
          chapterChars: _chars(20, first: 0),
        ),
        19,
      );
    });

    test(
      'a reparse with fewer chapters opens the last chapter, never the first',
      () {
        expect(
          readerOpeningChapter(
            savedChapter: 30,
            initialChapterIndex: 0,
            chapterChars: _chars(20, first: 0),
          ),
          19,
        );
        expect(
          readerOpeningChapter(
            savedChapter: 30,
            initialChapterIndex: 1,
            chapterChars: _chars(20, first: 0),
          ),
          19,
        );
      },
    );
  });

  group('returning to a book', () {
    testWidgets(
      'opens the chapter where the reading stopped, not the listened one',
      (t) async {
        final prefs = await _prefs({'readPos_ch_b1': 2});
        await t.pumpWidget(_reader(prefs, initialChapterIndex: 1));
        await _settle(t);
        expect(find.textContaining('capitulo numero 3'), findsOneWidget);
        expect(find.textContaining('capitulo numero 2'), findsNothing);
      },
    );

    testWidgets('a book never read opens where the listening is', (t) async {
      final prefs = await _prefs({});
      await t.pumpWidget(_reader(prefs, initialChapterIndex: 1));
      await _settle(t);
      expect(find.textContaining('capitulo numero 2'), findsOneWidget);
    });

    testWidgets('back to the Library and in again keeps the position', (
      t,
    ) async {
      final prefs = await _prefs({'readPos_ch_b1': 2});
      await t.pumpWidget(_reader(prefs, initialChapterIndex: 1));
      await _settle(t);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();

      expect(MirrorAppSettings(prefs).savedChapterIndex('b1'), 2);
      await t.pumpWidget(_reader(prefs, initialChapterIndex: 1));
      await _settle(t);
      expect(find.textContaining('capitulo numero 3'), findsOneWidget);
    });

    testWidgets(
      'a relaunch (new preferences instance) opens the saved chapter',
      (t) async {
        final first = await _prefs({'readPos_ch_b1': 3});
        await t.pumpWidget(_reader(first));
        await _settle(t);
        await t.pumpWidget(const SizedBox.shrink());
        // A kill and relaunch read the same stored values through a new instance.
        SharedPreferences.setMockInitialValues({'readPos_ch_b1': 3});
        final relaunched = await SharedPreferences.getInstance();
        await t.pumpWidget(_reader(relaunched, initialChapterIndex: 1));
        await _settle(t);
        expect(find.textContaining('capitulo numero 4'), findsOneWidget);
      },
    );

    testWidgets('a reparse with fewer chapters reopens the last chapter', (
      t,
    ) async {
      final prefs = await _prefs({'readPos_ch_b1': 30});
      await t.pumpWidget(
        _reader(prefs, initialChapterIndex: 1, fulltext: _book(3)),
      );
      await _settle(t);
      expect(find.textContaining('capitulo numero 3'), findsOneWidget);
    });

    testWidgets('every chapter change is persisted at once', (t) async {
      final prefs = await _prefs({'readPos_ch_b1': 1});
      await t.pumpWidget(_reader(prefs));
      await _settle(t);
      final state = t.state(find.byType(InstantReaderView)) as dynamic;

      expect(state.advanceToNextChapter(), isTrue);
      await t.pump();
      expect(MirrorAppSettings(prefs).savedChapterIndex('b1'), 2);
      expect(state.advanceToNextChapter(), isTrue);
      await t.pump();
      expect(MirrorAppSettings(prefs).savedChapterIndex('b1'), 3);
      expect(state.returnToPreviousChapter(), isTrue);
      await t.pump();
      expect(MirrorAppSettings(prefs).savedChapterIndex('b1'), 2);
    });

    testWidgets('opening a book never rewrites its saved position', (t) async {
      final prefs = await _prefs({'readPos_ch_b1': 2});
      await t.pumpWidget(_reader(prefs, initialChapterIndex: 1));
      await _settle(t);
      await t.pumpWidget(const SizedBox.shrink());
      expect(MirrorAppSettings(prefs).savedChapterIndex('b1'), 2);
    });
  });
}
