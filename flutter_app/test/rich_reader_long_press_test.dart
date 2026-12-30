// ANDROID-READER-LONG-PRESS: holding a word with a finger offers "Play from here".
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/rich_reader_surface.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final layout in ReaderLayout.values) {
    for (final turn in ['flip', 'slide', 'none']) {
      testWidgets(
        '${layout.name}, $turn: holding a word with a finger opens the menu',
        (tester) async {
          // The A8 reports its own touch slop (8 px), unlike the test default (18).
          tester.view.gestureSettings = const ui.GestureSettings(
            physicalTouchSlop: 8,
          );
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({
            'readerLayout': layout.rawValue,
            'pageTurnStyle': turn,
          });
          final settings = MirrorAppSettings(
            await SharedPreferences.getInstance(),
          );
          final paragraphs = List.generate(
            40,
            (i) => 'Sentence number $i of the chapter, long enough to wrap.',
          );
          final played = <int>[];
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SizedBox(
                  width: 400,
                  height: 500,
                  child: RichReaderSurface(
                    chapter: FulltextChapter(
                      index: 0,
                      text: paragraphs.join('\n'),
                      html: paragraphs.map((p) => '<p>$p</p>').join(),
                    ),
                    settings: settings,
                    background: Colors.white,
                    foreground: Colors.black,
                    bodyStyle: const TextStyle(fontSize: 16),
                    headingStyle: const TextStyle(fontSize: 24),
                    onCenterTap: () {},
                    onNextChapter: () => true,
                    onPreviousChapter: () => true,
                    onPlayFromHere: played.add,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final line = tester.getRect(
            find.textContaining('Sentence number 1 ', findRichText: true).first,
          );
          // A finger never holds perfectly still.
          final finger = await tester.startGesture(
            line.topLeft + const Offset(150, 10),
          );
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            await finger.moveBy(Offset(i.isEven ? 1 : -1, 0));
          }
          await finger.up();
          await tester.pumpAndSettle();

          expect(find.text('Play from here'), findsOneWidget);
          await tester.tap(find.text('Play from here'));
          await tester.pumpAndSettle();
          expect(played, hasLength(1));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }
}
