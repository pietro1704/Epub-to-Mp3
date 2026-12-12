import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

// iPhone 16e landscape 2026-11-30: the cover alone on the left; title, slider and
// controls on the right. A title wider than the column scrolls on one line.
void main() {
  const title = 'Um título sintético muito comprido que não cabe na coluna da direita';

  Future<void> pump(WidgetTester tester, {bool reduceMotion = false}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(844, 340);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: Scaffold(
            body: FullPlayerSheet(
              player: FakeAudioPlayerService(),
              bookTitle: title,
              author: 'Autora',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  double offset(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey('fullPlayer.marquee')),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .pixels;

  testWidgets('cover on the left; title and controls on the right', (tester) async {
    await pump(tester);
    final cover = tester.getRect(find.byKey(const ValueKey('fullPlayer.cover')));
    expect(cover.right, lessThan(422), reason: 'cover $cover');
    expect(cover.height, greaterThan(200), reason: 'cover $cover');
    for (final finder in [
      find.byKey(const ValueKey('fullPlayer.marquee')),
      find.text('Autora'),
      find.byType(Slider),
    ]) {
      expect(tester.getRect(finder).left, greaterThanOrEqualTo(cover.right), reason: '$finder');
      expect(tester.getRect(finder).bottom, lessThanOrEqualTo(340), reason: '$finder');
    }
    expect(tester.widget<Text>(find.text(title)).maxLines, 1);
    expect(tester.takeException(), isNull);

    expect(offset(tester), 0);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 2));
    expect(offset(tester), greaterThan(0), reason: 'a long title scrolls');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Reduce Motion keeps the long title still', (tester) async {
    await pump(tester, reduceMotion: true);
    expect(find.byKey(const ValueKey('fullPlayer.marquee')), findsNothing);
    expect(tester.widget<Text>(find.text(title)).overflow, TextOverflow.ellipsis);
    await tester.pumpAndSettle();
  });
}
