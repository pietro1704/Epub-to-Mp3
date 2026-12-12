import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Mirrors the 16e: an internal link opens a preview with "Go to position";
// a link with no destination shows a notice.
EbookFulltext _book() => EbookFulltext.fromJson({
  'jobId': 'j',
  'bookTitle': 'B',
  'bookAuthor': 'A',
  'chapters': [
    {
      'index': 0,
      'name': 'One',
      'text': 'Go to note. Gone. Lost. Found.',
      'html': '<p>Go to <a href="ch2.xhtml">note</a>. <a href="nowhere.xhtml">Gone</a>. <a href="ch2.xhtml#nope">Lost</a>. <a href="ch2.xhtml#real">Found</a>.</p>',
      'sourcePath': 'OEBPS/ch1.xhtml',
    },
    {
      'index': 1,
      'name': 'Two',
      'text': 'The target chapter text appears in the preview.',
      'sourcePath': 'OEBPS/ch2.xhtml',
      'anchors': {'real': 4},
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
  testWidgets('an internal link opens a preview with Go to position', (
    t,
  ) async {
    await _pump(t);
    await _tapWord(t, 'note');
    expect(
      find.byKey(const ValueKey('reader-link-preview-go')),
      findsOneWidget,
    );
    expect(find.textContaining('target chapter text'), findsOneWidget);
    t
        .widget<FilledButton>(
          find.byKey(const ValueKey('reader-link-preview-go')),
        )
        .onPressed!();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-link-preview-go')), findsNothing);
  });

  testWidgets('the broken-link notice is drawn by the reader itself', (t) async {
    await _pump(t);
    await _tapWord(t, 'Gone');
    expect(
      find.descendant(
        of: find.byType(InstantReaderView),
        matching: find.byType(SnackBar),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a link with no destination shows a notice', (t) async {
    await _pump(t);
    await _tapWord(t, 'Gone');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-link-preview-go')), findsNothing);
  });

  testWidgets(
    'a link to an id the target chapter does not have shows a notice',
    (t) async {
      await _pump(t);
      await _tapWord(t, 'Lost');
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.byKey(const ValueKey('reader-link-preview-go')),
        findsNothing,
      );
    },
  );

  testWidgets('a link to a known id still opens the preview', (t) async {
    await _pump(t);
    await _tapWord(t, 'Found');
    expect(
      find.byKey(const ValueKey('reader-link-preview-go')),
      findsOneWidget,
    );
  });
}
