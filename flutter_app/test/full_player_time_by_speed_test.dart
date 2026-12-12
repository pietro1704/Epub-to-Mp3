// IOS-PLAYER-TIME-SPEED-SCALED-20261201: the clock runs in real seconds at the chosen speed.
import 'package:flutter/material.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

void main() {
  testWidgets('elapsed and remaining follow the speed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService()
      ..duration = const Duration(seconds: 30);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(home: Scaffold(body: FullPlayerSheet(player: player))),
      ),
    );
    await tester.pump();
    expect(find.text('−0:30'), findsOneWidget);

    // Changing the speed recalculates, even while paused.
    await tester.ensureVisible(find.text('1x'));
    await tester.tap(find.text('1x'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();
    expect(find.text('−0:20'), findsOneWidget);

    await player.seek(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('0:10'), findsOneWidget);
    expect(find.text('−0:10'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 15);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 30);

    await player.seek(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('0:20'), findsOneWidget);
    expect(find.text('−0:00'), findsOneWidget);
  });
}
