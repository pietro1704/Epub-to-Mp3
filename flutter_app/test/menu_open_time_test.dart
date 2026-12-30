// FLUTTER-MENU-UNDER-100MS: a menu is fully drawn within 100 ms of the tap.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the reader menu finishes opening within 100 ms', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: InstantReaderView(
              fulltext: EbookFulltext.fromJson({
                'jobId': 'b',
                'bookTitle': 'Sample',
                'chapters': [
                  {'index': 0, 'name': 'Chapter', 'text': 'Text.'},
                ],
              }),
              bookId: 'b',
              onListenFrom: (_) async {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('reader-overflow-menu')));
    // The frame that builds the menu, then the time it has to finish opening.
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));

    final item = find.byWidgetPredicate(
      (w) => w is PopupMenuItem && '${w.key}'.contains('reader-menu-'),
    );
    expect(item, findsWidgets);
    final route = ModalRoute.of(t.element(item.first))!;
    expect(route.animation!.status, AnimationStatus.completed);
  });

  test('every popup menu uses the shared opening time', () {
    final call = RegExp(r'\b(PopupMenuButton|showMenu)\s*(<[^(]*>)?\(');
    final missing = <String>[];
    var calls = 0;
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in call.allMatches(source)) {
        calls++;
        final head = source.substring(match.end).trimLeft();
        if (!head.startsWith('popUpAnimationStyle: kMenuAnimationStyle')) {
          missing.add('${file.path}: ${match[0]}');
        }
      }
    }
    expect(calls, greaterThan(0));
    expect(missing, isEmpty);
  });
}
