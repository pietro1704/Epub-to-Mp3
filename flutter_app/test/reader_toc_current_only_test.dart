// IOS-TOC-CURRENT-ONLY-BLUE-20261201: only the current entry is highlighted, never its parents.
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

void main() {
  testWidgets('a parent opening the same chapter is not highlighted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: InstantReaderView(
            fulltext: EbookFulltext.fromJson({
              'jobId': 'book',
              'bookTitle': 'Synthetic',
              'chapters': [
                {'index': 0, 'name': 'One', 'text': 'First.'},
              ],
              'toc': [
                {
                  'title': 'Part parent',
                  'chapterIndex': 1,
                  'children': [
                    {'title': 'Child entry', 'chapterIndex': 1, 'children': []},
                  ],
                },
              ],
            }),
            bookId: 'book',
            player: FakeAudioPlayerService(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final contents = find.byKey(const ValueKey('reader-tool-contents'));
    if (contents.evaluate().isNotEmpty) {
      await tester.tap(contents);
    } else {
      await tester.tap(find.byKey(const ValueKey('reader-overflow-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reader-menu-contents')));
    }
    await tester.pumpAndSettle();

    final selected = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .where((tile) => tile.selected)
        .map((tile) => (tile.title! as Text).data)
        .toList();

    expect(selected, ['Child entry']);
  });
}
