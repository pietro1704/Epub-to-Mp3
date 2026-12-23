import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';

// The plain-text sentence reader (chapters without HTML) offers "Play from here"
// on a selection, like the rich reader and the iPhone 16e.
Widget _host(
  MirrorAppSettings settings,
  SentenceSpan span, {
  ValueChanged<int>? play,
}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: ReaderSpanChapterContent(
      spans: [span],
      settings: settings,
      fg: Colors.black,
      bodyStyle: const TextStyle(fontSize: 18),
      header: const Text('Chapter 2'),
      activeId: null,
      spanKeys: <String, GlobalKey>{},
      onPlayFromHere: play,
    ),
  ),
);

void main() {
  const span = SentenceSpan(
    id: 'chapter-2-sentence-1',
    text: 'Hello brave world',
    startChar: 100,
    endChar: 117,
  );

  testWidgets('long-press a word in a sentence, Play from here starts there', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    int? offset;
    await tester.pumpWidget(_host(settings, span, play: (v) => offset = v));

    final box = tester.getTopLeft(find.byType(EditableText));
    await tester.longPressAt(box + const Offset(75, 9));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play from here'));
    await tester.pumpAndSettle();

    expect(offset, isNotNull);
    expect(offset! >= 100 && offset! < 117, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a listening callback the sentence stays a plain Text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    await tester.pumpWidget(_host(settings, span));
    expect(find.byType(EditableText), findsNothing);
  });
}
