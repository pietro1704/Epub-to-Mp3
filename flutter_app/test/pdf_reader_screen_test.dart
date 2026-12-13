import 'support/fake_converter_core_json.dart';
import 'support/reader_scope.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/reader_listening_position.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_app/features/library/book_open_screen.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_app/features/conversion/pdf_ocr_preparer.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(FakeConverterCoreJson.install);
  TestWidgetsFlutterBinding.ensureInitialized();
  test('landscape fills the width; portrait keeps the whole page', () {
    expect(initialPdfZoom(landscape: true, fitZoom: 0.4, coverZoom: 1.0), 1.0);
    expect(initialPdfZoom(landscape: false, fitZoom: 0.4, coverZoom: 1.0), 0.4);
  });

  testWidgets(
    'Listen from this page starts the narration at the page on screen',
    (tester) async {
      SharedPreferences.setMockInitialValues({'reader.pdf.page.book-a': 2});
      final prefs = await SharedPreferences.getInstance();
      const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
      const p2 = 'Segunda pagina continua a historia com novas frases.';
      final map = PdfReadingAudioMap(
        [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
        [p1, p2],
      );
      ReaderListeningPosition? started;

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'book-a',
              title: 'A PDF',
              filePath: '/tmp/initial.pdf',
              prefs: prefs,
              loadDocument: () async {},
              loadNarration: () async => map,
              onListenFrom: (position) async => started = position,
              viewerBuilder: (context, path, initialPage, onPageChanged) =>
                  const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
      await tester.pumpAndSettle();

      expect(started?.chapterIndex, 0);
      expect(started?.textOffset, p1.length + 1);
    },
  );

  testWidgets('the reader turns to the page being narrated', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    const p2 = 'Segunda pagina continua a historia com novas frases.';
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
      [p1, p2],
    );
    final narration = StreamController<ReaderListeningPosition>();
    addTearDown(narration.close);

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'book-a',
            title: 'A PDF',
            filePath: '/tmp/initial.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async => map,
            followNarration: narration.stream,
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                Text('page:$initialPage'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('page:1'), findsOneWidget);

    narration.add(ReaderListeningPosition(0, p1.length + 5));
    await tester.pumpAndSettle();
    expect(find.text('page:2'), findsOneWidget);
  });

  testWidgets(
    'Listen appears once the audio narrates a book parsed after the PDF opened',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
      const p2 = 'Segunda pagina continua a historia com novas frases.';
      final map = PdfReadingAudioMap(
        [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
        [p1, p2],
      );
      var parsed = false;
      final narration = StreamController<ReaderListeningPosition>();
      addTearDown(narration.close);

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'book-a',
              title: 'A PDF',
              filePath: '/tmp/initial.pdf',
              prefs: prefs,
              loadDocument: () async {},
              loadNarration: () async => parsed ? map : null,
              onListenFrom: (_) async {},
              followNarration: narration.stream,
              viewerBuilder: (context, path, initialPage, onPageChanged) =>
                  const Text('viewer'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-tool-listen')), findsNothing);

      parsed = true;
      narration.add(ReaderListeningPosition(0, p1.length + 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-tool-listen')), findsOneWidget);
    },
  );

  testWidgets('Listen returns when the first narration load failed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: p1, sourcePath: 'page-1')],
      [p1],
    );
    var calls = 0;

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'book-a',
            title: 'A PDF',
            filePath: '/tmp/initial.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async {
              calls++;
              if (calls == 1) throw StateError('document busy');
              return map;
            },
            onListenFrom: (_) async {},
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                const Text('viewer'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('reader-tool-listen')), findsOneWidget);
  });

  testWidgets('the narrated sentence is highlighted on its page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    const p2 = 'Segunda pagina continua a historia com novas frases.';
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
      [p1, p2],
    );
    final narration = StreamController<ReaderListeningPosition>();
    addTearDown(narration.close);
    final highlight = ValueNotifier<PdfHighlight?>(null);
    addTearDown(highlight.dispose);

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'book-a',
            title: 'A PDF',
            filePath: '/tmp/initial.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async => map,
            followNarration: narration.stream,
            highlight: highlight,
            viewerBuilder: (context, path, initialPage, onPageChanged) =>
                const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(highlight.value, isNull);

    narration.add(ReaderListeningPosition(0, p1.length + 5));
    await tester.pumpAndSettle();
    expect(highlight.value?.page, 1);
    expect(highlight.value?.start, 0);
    expect(highlight.value?.end, p2.length);

    narration.add(ReaderListeningPosition(0, 3));
    await tester.pumpAndSettle();
    expect(highlight.value?.page, 0);
    expect(highlight.value?.end, p1.length);
  });

  group('PDF play choice', () {
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    const p2 = 'Segunda pagina continua a historia com novas frases.';
    Future<(List<ReaderListeningPosition>, List<int>)> pumpChoice(
      WidgetTester tester, {
      required int audioOffset,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final map = PdfReadingAudioMap(
        [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
        [p1, p2],
      );
      final started = <ReaderListeningPosition>[];
      final resumed = <int>[];
      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'book-a',
              title: 'A PDF',
              filePath: '/tmp/initial.pdf',
              prefs: prefs,
              loadDocument: () async {},
              loadNarration: () async => map,
              onListenFrom: (position) async => started.add(position),
              pausedAudio: () async => (
                position: ReaderListeningPosition(0, audioOffset),
                time: '0:45',
              ),
              resumeAudio: () async => resumed.add(1),
              viewerBuilder: (context, path, initialPage, onPageChanged) =>
                  const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reader-tool-listen')));
      await tester.pumpAndSettle();
      return (started, resumed);
    }

    testWidgets('audio on the visible page resumes without asking', (
      tester,
    ) async {
      final (started, resumed) = await pumpChoice(tester, audioOffset: 4);
      expect(find.byKey(const ValueKey('resume-choice-here')), findsNothing);
      expect(resumed, hasLength(1));
      expect(started, isEmpty);
    });

    testWidgets(
      'audio on another page asks, and Back to the audio resumes it',
      (tester) async {
        final (started, resumed) = await pumpChoice(
          tester,
          audioOffset: p1.length + 5,
        );
        expect(
          find.byKey(const ValueKey('resume-choice-here')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('resume-choice-audio')));
        await tester.pumpAndSettle();
        expect(resumed, hasLength(1));
        expect(started, isEmpty);
      },
    );

    testWidgets(
      'audio on another page asks, and Listen from here starts here',
      (tester) async {
        final (started, resumed) = await pumpChoice(
          tester,
          audioOffset: p1.length + 5,
        );
        await tester.tap(find.byKey(const ValueKey('resume-choice-here')));
        await tester.pumpAndSettle();
        expect(started.single.textOffset, 0);
        expect(resumed, isEmpty);
      },
    );
  });

  testWidgets('a page the person turned to is not pulled back to the audio', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const p1 = 'Primeira pagina com bastante texto para narrar aqui.';
    const p2 = 'Segunda pagina continua a historia com novas frases.';
    final map = PdfReadingAudioMap(
      [FulltextChapter(index: 4, text: '$p1 $p2', sourcePath: 'page-1')],
      [p1, p2],
    );
    final narration = StreamController<ReaderListeningPosition>();
    addTearDown(narration.close);
    late void Function(int) turn;

    await tester.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'book-a',
            title: 'A PDF',
            filePath: '/tmp/initial.pdf',
            prefs: prefs,
            loadDocument: () async {},
            loadNarration: () async => map,
            followNarration: narration.stream,
            viewerBuilder: (context, path, initialPage, onPageChanged) {
              turn = onPageChanged;
              return Text('page:$initialPage');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    narration.add(ReaderListeningPosition(0, p1.length + 5));
    await tester.pumpAndSettle();
    expect(find.text('page:2'), findsOneWidget);

    turn(1); // the person goes back to page 1 while page 2 is narrated
    await tester.pumpAndSettle();
    narration.add(ReaderListeningPosition(0, p1.length + 9));
    await tester.pumpAndSettle();
    expect(find.text('page:1'), findsOneWidget);
  });

  group('PDF reader routing', () {
    test('recognizes PDF extension case-insensitively', () {
      expect(isPdfFilePath('/books/novel.PDF'), isTrue);
      expect(isPdfFilePath('/books/novel.epub'), isFalse);
    });

    test('persists page independently by book id', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PdfPageStore(prefs);

      await store.savePage('book-a', 7);
      await store.savePage('book-b', 2);

      expect(store.loadPage('book-a'), 7);
      expect(store.loadPage('book-b'), 2);
      expect(store.loadPage('book-c'), 1);
    });

    testWidgets('PDF reader accepts initial file and renders injected viewer', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'book-a',
              title: 'A PDF',
              filePath: '/tmp/initial.pdf',
              prefs: prefs,
              loadDocument: () async {},
              viewerBuilder: (context, path, initialPage, onPageChanged) =>
                  Text('viewer:$path:$initialPage'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('viewer:/tmp/initial.pdf:1'), findsOneWidget);
      expect(find.text('A PDF'), findsOneWidget);
    });

    testWidgets('the reader wait shows the OCR page progress', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final gate = Completer<void>();
      pdfOcrProgress.value = (page: 4, total: 9);
      addTearDown(() => pdfOcrProgress.value = null);

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'wait',
              title: 'Waiting PDF',
              filePath: '/tmp/wait.pdf',
              prefs: prefs,
              loadDocument: () => gate.future,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Recognizing text: page 4 of 9'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('PDF reader shows loading then error from injected loader', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final loading = find.byKey(const Key('pdf-reader-loading'));

      await tester.pumpWidget(
        readerScope(
          prefs,
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PdfReaderScreen(
              bookId: 'broken',
              title: 'Broken PDF',
              filePath: '/tmp/broken.pdf',
              prefs: prefs,
              loadDocument: () async => throw StateError('cannot open PDF'),
            ),
          ),
        ),
      );
      expect(loading, findsOneWidget);
      await tester.pumpAndSettle();

      expect(find.textContaining('cannot open PDF'), findsOneWidget);
    });

    testWidgets('BookOpenScreen routes a PDF to PdfReaderScreen', (
      tester,
    ) async {
      final book = TestBookFixture.pdfBook();
      SharedPreferences.setMockInitialValues({
        'library.books.v1': '[${book.encode()}]',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const BookOpenScreen(bookId: 'pdf-book'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(PdfReaderScreen), findsOneWidget);
      expect(find.text('PDF Book'), findsOneWidget);
    });
  });
}

class TestBookFixture {
  static dynamic pdfBook() => BookEntity(
    id: 'pdf-book',
    title: 'PDF Book',
    filePath: '/tmp/book.pdf',
    displayFilename: 'book.pdf',
    addedAt: DateTime(2025, 1, 1),
  );
}
