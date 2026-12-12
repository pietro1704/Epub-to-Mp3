import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

class _RecordingPlayer extends FakeAudioPlayerService {
  final seeks = <Duration>[];
  final _durationController = StreamController<Duration?>.broadcast();

  @override
  Stream<Duration?> get durationChanges => _durationController.stream;

  @override
  set duration(Duration value) {
    super.duration = value;
    _durationController.add(value);
  }

  @override
  Future<void> dispose() async {
    await _durationController.close();
    await super.dispose();
  }

  @override
  Future<void> seek(Duration position, {int? index}) {
    seeks.add(position);
    return super.seek(position, index: index);
  }
}

Future<_RecordingPlayer> _openPlayer(
  WidgetTester tester, {
  Duration duration = const Duration(minutes: 2),
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final player = _RecordingPlayer()
    ..currentBookId = 'book'
    ..duration = duration;
  await player.setQueue([
    const ChapterProgress(index: 0, name: 'Live chapter', status: 'running'),
    const ChapterProgress(index: 1, name: 'Next chapter'),
  ]);
  addTearDown(player.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        home: Scaffold(
          body: FullPlayerSheet(player: player, bookId: 'book'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

Future<TestGesture> _startScrub(WidgetTester tester) async {
  final slider = find.byType(Slider);
  final gesture = await tester.startGesture(tester.getCenter(slider));
  await gesture.moveBy(const Offset(25, 0));
  await tester.pump();
  await gesture.moveBy(const Offset(30, 0));
  await tester.pump();
  return gesture;
}

void main() {
  testWidgets('seeking is disabled until the chapter has a duration', (
    tester,
  ) async {
    final player = await _openPlayer(tester, duration: Duration.zero);
    final slider = find.byType(Slider);

    expect(tester.widget<Slider>(slider).onChanged, isNull);
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(player.seeks, isEmpty);

    player.duration = const Duration(minutes: 2);
    await player.seek(Duration.zero);
    player.seeks.clear();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).onChanged, isNotNull);

    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(player.seeks, [const Duration(minutes: 1)]);
  });

  testWidgets('losing the duration while dragging discards the seek', (
    tester,
  ) async {
    final player = await _openPlayer(tester);
    final gesture = await _startScrub(tester);
    player.duration = Duration.zero;

    await gesture.up();
    await tester.pumpAndSettle();
    expect(player.seeks, isEmpty);
  });
  testWidgets('scrubbing a live chapter previews and seeks once on release', (
    tester,
  ) async {
    final player = await _openPlayer(tester);
    final gesture = await _startScrub(tester);
    final preview = tester.widget<Slider>(find.byType(Slider)).value;
    expect(preview, greaterThan(60));
    expect(player.seeks, isEmpty);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(player.seeks, [Duration(milliseconds: (preview * 1000).round())]);
  });

  testWidgets('cancelling a scrub resets the preview without seeking', (
    tester,
  ) async {
    final player = await _openPlayer(tester);
    final gesture = await _startScrub(tester);
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(player.seeks, isEmpty);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 0);
  });

  testWidgets('a chapter switch invalidates a pending scrub', (tester) async {
    final player = await _openPlayer(tester);
    final gesture = await _startScrub(tester);
    await player.setQueue([
      const ChapterProgress(index: 1, name: 'Next chapter'),
    ]);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(player.seeks, isEmpty);
  });

  testWidgets('a tap on the scrubber seeks once', (tester) async {
    final player = await _openPlayer(tester);
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(player.seeks, [const Duration(minutes: 1)]);
  });
}
