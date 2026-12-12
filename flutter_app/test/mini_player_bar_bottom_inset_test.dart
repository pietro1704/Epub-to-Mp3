import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/mini_player_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

void main() {
  testWidgets(
    'stays above the system navigation bar and keeps its height when it hides',
    (tester) async {
      final book = BookEntity(
        id: 'book1',
        title: 'Playing Book',
        author: 'Author A',
        filePath: '/tmp/book.pdf',
        displayFilename: 'book.pdf',
        addedAt: DateTime(2025, 1, 1),
      );
      SharedPreferences.setMockInitialValues({
        'library.books.v1': '[${book.encode()}]',
        'currentlyReadingBookId': 'book1',
      });
      final prefs = await SharedPreferences.getInstance();
      final fake = FakeAudioPlayerService();
      await fake.setQueue([const ChapterProgress(index: 0, name: 'Page 2')]);
      final inset = ValueNotifier<double>(15);
      addTearDown(inset.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            appDestinationProvider.overrideWith((ref) => AppDestination.reader),
            globalAudioPlayerProvider.overrideWithValue(fake),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ValueListenableBuilder<double>(
              valueListenable: inset,
              builder: (context, bottom, _) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: EdgeInsets.only(bottom: bottom),
                  viewPadding: EdgeInsets.only(bottom: bottom),
                ),
                child: const Align(
                  alignment: Alignment.bottomCenter,
                  child: Material(child: MiniPlayerBar()),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final screenBottom =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getBottomLeft(find.text('Playing Book')).dy,
        lessThanOrEqualTo(screenBottom - 15),
      );
      final height = tester.getSize(find.byType(MiniPlayerBar)).height;

      // Hiding the reader chrome hides the system bars too.
      inset.value = 0;
      await tester.pump();

      expect(tester.getSize(find.byType(MiniPlayerBar)).height, height);
    },
  );
}
