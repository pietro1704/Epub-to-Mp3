// TABLET-FLUTTER-NO-BOOK-NO-AUDIO-20261201: flutter_html tests every rule against
// every node, so a book-wide stylesheet must reach it once and pruned.
import 'package:flutter/material.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('only the rules a chapter can use are applied, once', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final css = [
      for (var i = 0; i < 300; i++) '.unused$i { margin: 0 }',
      '#absent p { margin: 0 }',
      '.used { font-style: italic }',
      'section > p.used { font-weight: bold }',
      'p:not(.other) { margin: 0 }',
    ].join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderHtmlChapterContent(
          html: '<section><p class="used">Synthetic words</p></section>',
          css: css,
          settings: settings,
          bg: Colors.white,
          fg: Colors.black,
          bodyStyle: const TextStyle(fontSize: 18),
          headingStyle: const TextStyle(fontSize: 24),
        ),
      ),
    );

    final html = tester.widget<Html>(find.byType(Html));
    expect(
      html.style.keys,
      containsAll(['.used', 'section > p.used', 'p:not(.other)']),
    );
    expect(html.style.keys.where((k) => k.contains('unused')), isEmpty);
    expect(html.style.keys, isNot(contains('#absent p')));
    expect(html.data, isNot(contains('<style>')));
  });
}
