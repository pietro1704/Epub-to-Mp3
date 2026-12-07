import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A8 2026-12-06: the paginated reader reopened pages before where the reader left.
// The saved position was restored before the opening picture decoded; the picture
// then pushed the text down, and the reader saved the earlier text it now showed.
// Laid out again, flutter_html also rebuilt its paragraphs, so the old measurement
// lost them and later page turns saved nothing. The 16e reopens on the saved page.
void main() {
  testWidgets('the saved page survives the picture that decodes above it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final png = base64Encode(
      File('test/fixtures/reader_image_400x900.png').readAsBytesSync(),
    );
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final paragraphs = List.generate(
      80,
      (i) => 'Parágrafo número ${i + 1} com texto bastante para ocupar linhas.',
    );
    final text = paragraphs.join('\n');
    final target = text.indexOf('Parágrafo número 40 ');
    final reported = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RichReaderSurface(
            chapter: FulltextChapter(
              index: 0,
              text: text,
              html:
                  '<p><img alt="" src="data:image/png;base64,$png"/></p>'
                  '${paragraphs.map((p) => '<p>$p</p>').join()}',
            ),
            settings: settings,
            background: Colors.white,
            foreground: Colors.black,
            bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
            headingStyle: const TextStyle(fontSize: 24),
            initialSourceOffset: target,
            onVisibleTextOffset: reported.add,
          ),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
    }

    await settle();
    final paragraph = tester.getRect(
      find.textContaining('Parágrafo número 40 ', findRichText: true),
    );
    expect(paragraph.top, greaterThanOrEqualTo(0), reason: 'paragraph $paragraph');
    expect(paragraph.top, lessThan(700 - 28), reason: 'paragraph $paragraph');
    final saved = reported.whereType<int>().last;
    expect(saved, lessThanOrEqualTo(target));
    expect(
      saved,
      greaterThan(text.indexOf('Parágrafo número 30 ')),
      reason: 'the saved position stays on the restored page',
    );

    await tester.tapAt(const Offset(370, 350));
    await settle();
    expect(reported.last, isNotNull, reason: 'a page turn still saves its position');
    expect(reported.last!, greaterThan(saved));
  });
}
