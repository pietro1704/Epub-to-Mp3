import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

// Web audit of #1868 gaps, checked on Flutter: SVG covers, publisher CSS rules kept next to
// @charset/@namespace/@media/!important, and a tall picture that fits one screen in proportion.
Future<Widget> _content(
  String html, {
  String? css,
  double? maxImageHeight,
}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: 400,
          child: ReaderHtmlChapterContent(
            html: html,
            css: css,
            maxImageHeight: maxImageHeight,
            settings: settings,
            bg: Colors.white,
            fg: Colors.black,
            bodyStyle: const TextStyle(fontSize: 18),
            headingStyle: const TextStyle(fontSize: 24),
          ),
        ),
      ),
    ),
  );
}

String _png() => base64Encode(
  File('test/fixtures/reader_image_400x240.png').readAsBytesSync(),
);

void main() {
  testWidgets('an SVG cover wrapping an <image> shows the picture', (
    tester,
  ) async {
    final png = _png();
    await tester.pumpWidget(
      await _content(
        '<div><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
        'viewBox="0 0 400 240"><image width="400" height="240" '
        'xlink:href="data:image/png;base64,$png"/></svg></div>',
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
  });

  for (final (name, css) in [
    ('@charset', '@charset "utf-8";\np { font-style: italic; }'),
    (
      '@namespace',
      '@namespace url(http://www.w3.org/1999/xhtml);\np { font-style: italic; }',
    ),
    ('@media', '@media print { p { color: red; } }\np { font-style: italic; }'),
    ('!important', 'p { font-style: italic !important; }'),
    ('a leading BOM', '\uFEFFp { font-style: italic; }'),
    (
      'a BOM before @charset',
      '\uFEFF@charset "utf-8";\np { font-style: italic; }',
    ),
    ('@import', '@import url("other.css");\np { font-style: italic; }'),
    ('a leading comment', '/* publisher */\np { font-style: italic; }'),
  ]) {
    testWidgets('a publisher rule survives $name', (tester) async {
      await tester.pumpWidget(await _content('<p>text</p>', css: css));
      final html = tester.widget<Html>(find.byType(Html));
      expect(html.style['p']?.fontStyle, FontStyle.italic);
    });
  }

  for (final (name, css) in [
    ('@charset', '@charset "utf-8";'),
    ('@import', '@import url("other.css");'),
    ('a comment', '/* x */'),
    ('@media print', '@media print { p { color: red; } }'),
    ('a BOM', '\uFEFF'),
  ]) {
    testWidgets('margins survive $name', (tester) async {
      await tester.pumpWidget(
        await _content('<p>text</p>', css: '$css\np { margin-top: 10px; }'),
      );
      final p = tester.widget<Html>(find.byType(Html)).style['p'];
      expect(p?.margin?.top?.value, 10, reason: 'margin lost');
    });
  }

  testWidgets('a tall picture fits the page height and keeps its proportion', (
    tester,
  ) async {
    final png = _png();
    await tester.pumpWidget(
      await _content(
        '<p><img alt="tall" src="data:image/png;base64,$png"/></p>',
        maxImageHeight: 100,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    final size = tester.getSize(find.byType(Image));
    expect(size.height, lessThanOrEqualTo(100.0));
    expect(size.width / size.height, closeTo(400 / 240, 0.05), reason: '$size');
  });
}
