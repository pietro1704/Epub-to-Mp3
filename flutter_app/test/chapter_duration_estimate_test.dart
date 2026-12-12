import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/chapter_duration_estimate.dart';
import 'package:flutter_app/features/playback/playback_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

void main() {
  setUp(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });

  tearDown(() => ConverterCoreJson.shared = null);

  test(
    'text estimates use converter-core 200 wpm baseline and scalar offsets',
    () {
      final text = List.filled(200, 'word').join(' ');
      expect(estimateChapterDurationSeconds(text: text), closeTo(60.0, 1e-6));
      expect(
        estimateChapterDurationSeconds(
          text: 'one two three four',
          textOffset: 8,
        ),
        closeTo(0.6, 1e-6),
      );
      expect(
        estimateChapterDurationSeconds(chars: 1500, textOffset: 300),
        closeTo(80.0, 1e-6),
      );
    },
  );

  test('estimate requests carry word counts, never the chapter text', () {
    final core = _RecordingCore();
    const marker = 'palavrasintetica';
    final text = List.filled(5000, marker).join(' ');
    expect(
      estimateChapterDurationSeconds(text: text, core: core),
      closeTo(1500.0, 1e-6),
    );
    expect(
      estimateChapterDurationSeconds(
        text: 'one two three four',
        textOffset: 8,
        core: core,
      ),
      closeTo(0.6, 1e-6),
    );
    expect(core.requests, hasLength(2));
    for (final request in core.requests) {
      final encoded = jsonEncode(request);
      expect(encoded, isNot(contains(marker)));
      expect(encoded.length, lessThan(128));
      final entry = (request['chapters'] as List).single as Map;
      expect(entry.containsKey('text'), isFalse);
    }
    expect(((core.requests[0]['chapters'] as List).single as Map)['words'], 5000);
    expect(((core.requests[1]['chapters'] as List).single as Map)['words'], 2);
  });

  testWidgets(
    'Now Playing, PlaybackCoordinator and in-app remaining time show identical pre-synthesis duration',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final player = FakeAudioPlayerService()..currentBookId = 'book-1';
      await player.setQueue([
        const ChapterProgress(
          index: 0,
          name: 'Opening',
          status: 'pending',
          chars: 1800,
        ),
      ]);
      final handler = BackgroundAudioHandler(player);
      final coordinator = PlaybackCoordinator(player);
      addTearDown(handler.dispose);
      addTearDown(coordinator.dispose);

      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'Test Book',
          chapterTitle: 'Opening',
          chapterIndex: 0,
        ),
      );

      // 1800 chars -> 120s = 2:00 across Now Playing, coordinator and scrubber.
      expect(handler.mediaItem.value?.duration, const Duration(seconds: 120));
      expect(coordinator.snapshot.duration, const Duration(seconds: 120));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: FullPlayerSheet(
                player: player,
                bookTitle: 'Test Book',
                bookId: 'book-1',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('≈ −2:00'), findsOneWidget);
    },
  );

  testWidgets(
    'running chapter keeps converter-core text estimate identical across Now Playing and scrubber',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final estimated = estimateChapterDurationSeconds(
        text: List.filled(300, 'word').join(' '),
      );
      expect(estimated, closeTo(90.0, 1e-6));

      final player = FakeAudioPlayerService()
        ..currentBookId = 'book-1'
        ..duration = const Duration(seconds: 12);
      await player.setQueue([
        ChapterProgress(
          index: 0,
          name: 'Streaming',
          status: 'running',
          downloadUrl: 'growing://req-1',
          durationSeconds: estimated,
        ),
      ]);
      final handler = BackgroundAudioHandler(player);
      final coordinator = PlaybackCoordinator(player);
      addTearDown(handler.dispose);
      addTearDown(coordinator.dispose);

      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'Test Book',
          chapterTitle: 'Streaming',
          chapterIndex: 0,
        ),
      );

      expect(handler.mediaItem.value?.duration, const Duration(seconds: 90));
      expect(coordinator.snapshot.duration, const Duration(seconds: 90));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: FullPlayerSheet(
                player: player,
                bookTitle: 'Test Book',
                bookId: 'book-1',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('≈ −1:30'), findsOneWidget);
    },
  );
}

/// Records every estimate request on its way to the converter library.
class _RecordingCore extends FakeConverterCoreJson {
  final requests = <Map<String, dynamic>>[];

  @override
  Map<String, dynamic> chapterDurationEstimates(Map<String, dynamic> request) {
    requests.add(request);
    return super.chapterDurationEstimates(request);
  }
}
