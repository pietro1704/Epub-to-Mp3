import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Apple #1852: an image-only title page (centered picture, then an empty page-break
// block) opened as two pages, the second blank, with the picture off center.
void main() {
  for (final variant in <String, String Function(String)>{
    'trailing empty blocks': (png) =>
        '<p style="text-align:center"><img alt="" src="data:image/png;base64,$png"/></p><p>&nbsp;</p><p><br/></p>',
    'leading empty block': (png) =>
        '<p>&nbsp;</p><p style="text-align:center"><img alt="" src="data:image/png;base64,$png"/></p>',
  }.entries) {
    testWidgets(
      'an image-only page stays one page with the image centered: ${variant.key}',
      (tester) async {
        SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
        final settings = MirrorAppSettings(
          await SharedPreferences.getInstance(),
        );
        final png = base64Encode(
          File('test/fixtures/reader_image_400x900.png').readAsBytesSync(),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 600,
                  height: 360,
                  child: RichReaderSurface(
                    chapter: FulltextChapter(
                      index: 0,
                      text: '',
                      html: variant.value(png),
                    ),
                    settings: settings,
                    background: Colors.white,
                    foreground: Colors.black,
                    bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
                    headingStyle: const TextStyle(fontSize: 24),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();

        final indicator = tester.widget<Text>(find.textContaining(' / '));
        expect(
          indicator.data,
          '1 / 1',
          reason: 'img ${tester.getRect(find.byType(Image))}',
        );
        final image = tester.getRect(find.byType(Image));
        final surface = tester.getRect(find.byType(RichReaderSurface));
        expect(
          image.center.dx,
          closeTo(surface.center.dx, 2),
          reason: 'image $image in surface $surface',
        );
      },
    );
  }
}
