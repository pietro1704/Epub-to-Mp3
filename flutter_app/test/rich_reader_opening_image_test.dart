import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 16e 2026-11-30: an opening picture was split across pages and a tap no longer
// turned the page. Publisher margins push a page-capped picture below the first
// page, so the first page boundary is the picture itself.
void main() {
  testWidgets('an opening picture with margins is whole and one tap leaves it', (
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
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RichReaderSurface(
            chapter: FulltextChapter(
              index: 0,
              text: 'x',
              html:
                  '<p style="margin:6em 0"><img alt="" src="data:image/png;base64,$png"/></p>'
                  '${'<p>Uma frase sintética depois da figura.</p>' * 80}',
            ),
            settings: settings,
            background: Colors.white,
            foreground: Colors.black,
            bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
            headingStyle: const TextStyle(fontSize: 24),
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
    var image = tester.getRect(find.byType(Image));
    expect(image.top, greaterThanOrEqualTo(0), reason: 'image $image');
    expect(image.bottom, lessThanOrEqualTo(700 - 28), reason: 'image $image');

    await tester.tapAt(const Offset(370, 350));
    await settle();
    image = tester.getRect(find.byType(Image));
    expect(image.bottom, lessThanOrEqualTo(0.5), reason: 'image $image');
  });
}
