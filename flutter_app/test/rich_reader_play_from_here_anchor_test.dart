import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Double-clicks the middle of the paragraph showing [shown], picks
/// "Play from here" and returns the requested source offsets.
Future<List<int>> playFrom(
  WidgetTester tester,
  String html,
  String text,
  String shown,
) async {
  SharedPreferences.setMockInitialValues({'readerLayout': 'scroll'});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  final offsets = <int>[];
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RichReaderSurface(
          chapter: FulltextChapter(index: 0, text: text, html: html),
          settings: settings,
          background: Colors.white,
          foreground: Colors.black,
          bodyStyle: const TextStyle(fontSize: 16),
          headingStyle: const TextStyle(fontSize: 20),
          onPlayFromHere: offsets.add,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final paragraph = tester.renderObject<RenderParagraph>(
    find.textContaining(shown, findRichText: true).last,
  );
  final start = paragraph.text.toPlainText().indexOf(shown);
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 3),
      )
      .first;
  final word = paragraph.localToGlobal(box.toRect().center);
  await tester.tapAt(word, kind: PointerDeviceKind.mouse);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tapAt(word, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
  await tester.tapAt(
    word,
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Play from here'));
  await tester.pump();
  return offsets;
}

void main() {
  // The shown text keeps soft hyphens that the narrated text does not have, so
  // these blocks cannot be matched as a whole.
  testWidgets('a list item shown differently from the source starts there', (
    tester,
  ) async {
    const text =
        'Opening line. Lantern light waited by the quay. Gulls slept. '
        'Closing words.';
    final offsets = await playFrom(
      tester,
      '<p>Opening line.</p><ol><li>Lan&shy;tern light waited by the quay.</li>'
          '<li>Gulls slept.</li></ol><p>Closing words.</p>',
      text,
      'light waited',
    );
    expect(offsets, hasLength(1));
    expect(offsets.single, greaterThanOrEqualTo(text.indexOf('light')));
    expect(offsets.single, lessThan(text.indexOf(' waited')));
  });

  testWidgets('a last table cell shown differently is never ignored', (
    tester,
  ) async {
    const text = 'Fish & chips today. Cell alpha Harbour mast beta cell.';
    final offsets = await playFrom(
      tester,
      '<p>Fish &amp; chips&nbsp;today.</p><table><tr><td>Cell alpha</td></tr>'
          '<tr><td>Har&shy;bour mast beta cell.</td></tr></table>',
      text,
      'mast beta',
    );
    expect(offsets, hasLength(1));
    expect(offsets.single, greaterThanOrEqualTo(text.indexOf('Harbour')));
  });
}
