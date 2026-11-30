import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/views/reader_chapter_content.dart';

// Paragraph margin-right and padding-left, case for case with the Apple reader.
Future<void> _show(WidgetTester tester, String html, String css) async {
  SharedPreferences.setMockInitialValues({});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: ReaderHtmlChapterContent(
              html: html,
              css: css,
              settings: settings,
              bg: Colors.white,
              fg: Colors.black,
              bodyStyle: const TextStyle(fontSize: 18),
              headingStyle: const TextStyle(fontSize: 24),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _text =
    'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu';

/// The paragraph's left and right edges inside the 400 px page.
Future<(double, double)> _edges(
  WidgetTester tester,
  String css, {
  String wrapper = '',
  String paragraph = '',
}) async {
  await _show(tester, '<div $wrapper><p $paragraph>$_text</p></div>', css);
  final finder = find.textContaining('alpha', findRichText: true).last;
  final box = tester.renderObject<RenderBox>(finder);
  final left = tester.getTopLeft(finder).dx;
  return (left, left + box.size.width);
}

void main() {
  const own = 'class="m"';
  const outer = 'class="w"';

  testWidgets('margin-right narrows the paragraph', (tester) async {
    final plain = await _edges(tester, '');
    for (final (css, wrapper, paragraph) in [
      ('.m { margin-right: 60px }', '', own),
      ('', '', 'style="margin-right: 60px"'),
      ('.m { margin: 0 60px 0 0 }', '', own),
      ('.w { margin-right: 60px }', outer, ''),
      ('div > p { margin-right: 60px }', '', ''),
      ('.w { margin-right: 20px } .m { margin-right: 40px }', outer, own),
    ]) {
      expect(
        await _edges(tester, css, wrapper: wrapper, paragraph: paragraph),
        (plain.$1, plain.$2 - 60),
        reason: '$css $paragraph',
      );
    }
  });

  testWidgets('padding-left moves the left edge only', (tester) async {
    final plain = await _edges(tester, '');
    for (final (css, wrapper, paragraph) in [
      ('.m { padding-left: 60px }', '', own),
      ('', '', 'style="padding-left: 60px"'),
      ('.m { padding: 0 0 0 60px }', '', own),
      ('.w { padding-left: 60px }', outer, ''),
      ('div p { padding-left: 60px }', '', ''),
      ('.m { margin-left: 20px; padding-left: 40px }', '', own),
    ]) {
      expect(
        await _edges(tester, css, wrapper: wrapper, paragraph: paragraph),
        (plain.$1 + 60, plain.$2),
        reason: '$css $paragraph',
      );
    }
  });
}
