import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/chapter_range_picker.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/conversion/manual_conversion_inputs.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_converter_core_json.dart';
import 'package:shared_preferences/shared_preferences.dart';

// CONVERT-CHAPTER-RANGE-PICKER: a print-dialog style "All chapters / Range" choice with From and
// To lists of the book's chapters. It fills the same text the range field uses, both ways.
const _labels = [
  '1 Introdução',
  '2 Mercado',
  '2.1 Frutas',
  '2.2 Pães',
  '3 Conclusão',
];

Future<TextEditingController> _pumpPicker(
  WidgetTester tester, {
  List<String>? labels = _labels,
  String text = '',
}) async {
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ListView(
          children: [
            TextField(
              key: const ValueKey('range-text'),
              controller: controller,
            ),
            ChapterRangePicker(controller: controller, chapterLabels: labels),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Finder _dropdown(String key) => find.byKey(ValueKey(key));

DropdownButton<int> _button(WidgetTester tester, String key) =>
    tester.widget<DropdownButton<int>>(
      find.descendant(
        of: _dropdown(key),
        matching: find.byType(DropdownButton<int>),
      ),
    );

Future<void> _choose(WidgetTester tester, String key, String label) async {
  await tester.tap(_dropdown(key));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

class _NoRangeRule extends FakeConverterCoreJson {
  @override
  Map<String, dynamic>? chapterRange(Map<String, dynamic> request) => null;
}

void main() {
  setUp(FakeConverterCoreJson.install);

  test('the chapter list comes from Rust on every native platform, Android included', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final labels = await chapterLabelsLoader(
      structure: (_) async => {
        'chapters': [
          {'index': '1', 'name': 'One'},
          {'index': '2.1', 'name': 'Nested'},
        ],
      },
    )('book.epub');
    expect(labels, ['1 One', '2.1 Nested']);
  });



  test('without the Rust rule a typed range is not parsed in Dart', () {
    ConverterCoreJson.shared = _NoRangeRule();
    expect(parseChapterRange('2.1', chapterLabels: _labels).error, isNotNull);
    expect(parseChapterRange('2.1', chapterLabels: _labels).start, isNull);
    expect(chapterRangeFromText('2', 5), (all: false, from: null, to: null));
    expect(chapterRangeText(1, 3, _labels), '2-4');
  });
  test('labels carry the Rust chapter index, nested levels included', () {
    expect(
      chapterRangeLabels([
        {'index': '1', 'name': 'Introdução'},
        {'index': '2.1', 'name': 'Frutas'},
        {'index': '', 'name': 'Sem número'},
        {'index': '4', 'name': ''},
      ]),
      ['1 Introdução', '2.1 Frutas', '3 Sem número', '4'],
    );
  });

  test('range text and picker positions convert both ways', () {
    expect(chapterRangeFromText('', 5), (all: true, from: null, to: null));
    expect(chapterRangeFromText(' 1-3 ', 5), (all: false, from: 0, to: 2));
    expect(chapterRangeFromText('2', 5), (all: false, from: 1, to: 1));
    expect(chapterRangeFromText('0', 5), (all: false, from: null, to: null));
    expect(chapterRangeFromText('3-9', 5), (all: false, from: null, to: null));
    expect(chapterRangeFromText('3-1', 5), (all: false, from: null, to: null));
    expect(chapterRangeFromText('x', 5), (all: false, from: null, to: null));
    expect(chapterRangeText(0, 2), '1-3');
    expect(chapterRangeText(1, 1), '2');
    expect(chapterRangeText(0, 0, _labels), '1');
    expect(chapterRangeText(2, 3, _labels), '2.1-2.2');
  });

  testWidgets('without a book the picker is disabled', (tester) async {
    await _pumpPicker(tester, labels: null);
    expect(find.byKey(const ValueKey('chapter-range-from')), findsNothing);
    expect(find.byKey(const ValueKey('chapter-range-to')), findsNothing);
    final choice = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(choice.onSelectionChanged, isNull);
    expect(find.text('Choose a book to pick its chapters.'), findsOneWidget);
  });

  testWidgets('choosing From and To fills the range text', (tester) async {
    final controller = await _pumpPicker(tester);
    expect(
      find.byKey(const ValueKey('chapter-range-from')),
      findsNothing,
      reason: 'All chapters hides From and To, like iOS and macOS',
    );

    await tester.tap(find.text('Range'));
    await tester.pumpAndSettle();
    expect(controller.text, '1-3', reason: 'Range starts as the whole book');

    await _choose(tester, 'chapter-range-from', '2 Mercado');
    expect(controller.text, '2-3');
    await _choose(tester, 'chapter-range-to', '2.2 Pães');
    expect(controller.text, '2-2.2');

    await tester.tap(find.text('All chapters'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
  });

  testWidgets('typing in the range field moves the picker', (tester) async {
    await _pumpPicker(tester);
    await tester.enterText(find.byKey(const ValueKey('range-text')), '2.1-2.2');
    await tester.pumpAndSettle();
    expect(_button(tester, 'chapter-range-from').value, 2);
    expect(_button(tester, 'chapter-range-to').value, 3);

    await tester.enterText(find.byKey(const ValueKey('range-text')), '');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chapter-range-from')), findsNothing);
  });

  testWidgets('To cannot be before From', (tester) async {
    final controller = await _pumpPicker(tester, text: '2.1-3');
    final to = _button(tester, 'chapter-range-to');
    expect(
      [for (final item in to.items!) item.enabled],
      [false, false, true, true, true],
    );

    await _choose(tester, 'chapter-range-from', '3 Conclusão');
    expect(controller.text, '3', reason: 'a From past To moves To along');
  });

  testWidgets('the screen lists the chosen book chapters from Rust', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final loaded = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          embeddedConverterProvider.overrideWithValue(
            const _NoParseConverter(),
          ),
          chapterLabelsLoaderProvider.overrideWithValue((path) async {
            loaded.add(path);
            return _labels;
          }),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ConvertScreen(initialFilePath: '/tmp/book.epub'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(loaded, ['/tmp/book.epub']);
    final choice = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(choice.onSelectionChanged, isNotNull);
  });

  testWidgets('pt-BR labels the picker in Portuguese', (tester) async {
    final controller = TextEditingController(text: '1-3');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ChapterRangePicker(
            controller: controller,
            chapterLabels: _labels,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Todos os capítulos'), findsOneWidget);
    expect(find.text('Intervalo'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Primeiro capítulo')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Último capítulo')), findsOneWidget);
  });

  testWidgets(
    'choosing 1 Intro writes 1, never 0, and nested 2.1 ranges round-trip with book numbering',
    (tester) async {
      const book = [
        '1 Intro',
        '2 Mercado',
        '2.1 Frutas',
        '2.2 Pães',
        '3 Conclusão',
      ];
      final controller = await _pumpPicker(tester, labels: book);

      await tester.tap(find.text('Range'));
      await tester.pumpAndSettle();
      expect(controller.text, '1-3');

      await _choose(tester, 'chapter-range-to', '1 Intro');
      expect(controller.text, '1', reason: 'choosing 1 Intro must write 1, never 0');

      await _choose(tester, 'chapter-range-from', '2.1 Frutas');
      expect(controller.text, '2.1');
      await _choose(tester, 'chapter-range-to', '2.2 Pães');
      expect(controller.text, '2.1-2.2');

      await tester.enterText(find.byKey(const ValueKey('range-text')), '2.1-3');
      await tester.pumpAndSettle();
      expect(_button(tester, 'chapter-range-from').value, 2);
      expect(_button(tester, 'chapter-range-to').value, 4);

      await tester.enterText(find.byKey(const ValueKey('range-text')), '0');
      await tester.pumpAndSettle();
      expect(_button(tester, 'chapter-range-from').value, isNull);
      expect(_button(tester, 'chapter-range-to').value, isNull);
    },
  );
}

final class _NoParseConverter extends UnavailableEmbeddedConverter {
  const _NoParseConverter();

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async => EbookFulltext.fromJson({'jobId': jobId, 'chapters': <Object>[]});
}
