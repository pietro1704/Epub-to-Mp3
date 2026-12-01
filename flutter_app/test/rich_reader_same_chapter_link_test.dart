import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a link to a place in the same chapter reaches the reader like any other link', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    String? tapped;
    var turns = 0;
    var toggles = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 600,
              height: 400,
              child: RichReaderSurface(
                chapter: FulltextChapter(
                  index: 0,
                  text: 'go\nplain',
                  html: '<p><a href="#t">go</a></p><p>plain</p>',
                ),
                settings: settings,
                background: Colors.white,
                foreground: Colors.black,
                bodyStyle: const TextStyle(fontSize: 20),
                headingStyle: const TextStyle(fontSize: 24),
                onLinkTap: (href) => tapped = href,
                onCenterTap: () => toggles++,
                onPreviousChapter: () {
                  turns++;
                  return false;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = find.textContaining('go', findRichText: true).first;
    final link = tester.getTopLeft(text) + const Offset(8, 10);
    expect(link.dx, lessThan(600 * .18));
    await tester.tapAt(link);
    await tester.pumpAndSettle();
    expect(tapped, '#t');
    expect(turns, 0);
    expect(toggles, 0);

    // The rest of the zone still turns the page.
    await tester.tapAt(const Offset(30, 300));
    await tester.pumpAndSettle();
    expect(turns, 1);
  });
}
