import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The text is converter-core's projection of the markup: entities decoded, one space between words.
const _html = '<p>Fish &amp; chips&nbsp;today.</p>'
    '<ol><li>First entry</li><li>Second entry 1. again</li></ol>'
    '<ul><li>Loose bullet</li></ul>'
    '<table><tr><td>Cell alpha</td><td>Cell beta</td></tr></table>'
    '<p>Closing words after the table.</p>';
const _text =
    'Fish & chips today. First entry Second entry 1. again Loose bullet '
    'Cell alpha Cell beta Closing words after the table.';

void main() {
  testWidgets('every visible word maps to its own place in the source', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'scroll'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: RichReaderSurface(
            chapter: FulltextChapter(index: 0, text: _text, html: _html),
            settings: settings,
            background: Colors.white,
            foreground: Colors.black,
            bodyStyle: const TextStyle(fontSize: 16),
            headingStyle: const TextStyle(fontSize: 20),
            onPlayFromHere: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final geometry = ReaderDocumentGeometry.measure(
      tester.renderObject<RenderBox>(find.byType(SelectionContainer).first),
      _text,
    );
    final wrong = <String>[];
    final seen = <String>{};
    for (final segment in geometry.segments) {
      final shown = segment.render.text.toPlainText(
        includeSemanticsLabels: false,
      );
      for (final word in RegExp(r'[A-Za-z]{4,}').allMatches(shown)) {
        seen.add(word[0]!);
        final source = geometry.sourceOffsetForContentOffset(
          segment.start + word.start,
        );
        if (source == null || !_text.substring(source).startsWith(word[0]!)) {
          wrong.add('${word[0]} -> $source');
        }
      }
    }
    expect(seen, containsAll(['chips', 'First', 'bullet', 'alpha', 'beta']));
    expect(wrong, isEmpty);
  });
}
