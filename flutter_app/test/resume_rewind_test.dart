import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/playback_resume_persistence.dart';
import 'package:flutter_app/features/playback/resume_rewind.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/mock_just_audio_platform.dart';

// RESUME-REWIND-AFTER-PAUSE: a resumed book steps back after a short (5 min) or
// long (1 day) pause. converter-core decides how far; Flutter keeps each book's
// last listening time, shows the two choices and applies the seek.

/// The rule itself is converter-core's (EPUB2MP3_CONVERTER_FFI points at a built converter-ffi).
final _withoutCore = ConverterCoreJson.available
    ? false
    : 'Set EPUB2MP3_CONVERTER_FFI to a built converter-ffi library';

const _options = ResumeRewindOptions(
  options: [0, 5, 10, 15, 30, 60],
  shortDefault: 10,
  longDefault: 30,
  microOptions: [0, 1, 2, 3, 5],
  microDefault: 2,
);

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 12, 7, 9);

  group('Last listening time of a book', () {
    late SharedPreferences preferences;
    late FakeAudioPlayerService player;
    late PlaybackResumePersistence persistence;
    var now = t0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
      player = FakeAudioPlayerService()..currentBookId = 'book';
      await player.setQueue(const [
        ChapterProgress(index: 0, name: 'First', status: 'completed'),
      ]);
      await player.seek(const Duration(seconds: 40), index: 0);
      now = t0;
      persistence = PlaybackResumePersistence(
        player: player,
        preferences: preferences,
        bookId: () => 'book',
        now: () => now,
      );
    });

    tearDown(() async {
      await persistence.dispose();
      await player.dispose();
    });

    DateTime? heardAt() => ResumeStore(preferences).loadBookHeardAt('book');

    test('pausing audio that was playing records the pause time', () async {
      await player.play();
      now = t0.add(const Duration(minutes: 3));
      await player.pause();
      await _tick();
      await persistence.save(force: true);
      expect(heardAt(), now);
    });

    test('a restored queue that never played records no listening', () async {
      await player.pause();
      await _tick();
      persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
      await _tick();
      expect(ResumeStore(preferences).loadBookPosition('book'), isNotNull);
      expect(heardAt(), isNull);
    });

    test('saves while paused keep the time of the pause', () async {
      await player.play();
      await player.pause();
      await _tick();
      now = t0.add(const Duration(hours: 2));
      persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
      await _tick();
      await persistence.save(force: true);
      expect(heardAt(), t0);
    });
  });

  group('Rewind on resume (converter-core)', skip: _withoutCore, () {
    late SharedPreferences preferences;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
    });

    Future<double> rewindAfter(
      Duration? pause, {
      double position = 120,
      int? short,
      int? long,
    }) async {
      if (pause != null) {
        await ResumeStore(preferences)
            .saveBookPosition('book', 0, position, heardAt: t0);
      }
      return ResumeRewind(
        preferences: preferences,
        now: () => t0.add(pause ?? Duration.zero),
      ).seconds('book', position, shortSeconds: short, longSeconds: long);
    }

    test('under 5 minutes a micro pause steps back 2 s', () async {
      expect(await rewindAfter(null), 0, reason: 'never heard: no pause');
      expect(await rewindAfter(const Duration(minutes: 4)), 2);
    });

    test(
      'a short pause steps back 10 s and a long one 30 s by default',
      () async {
        expect(await rewindAfter(const Duration(minutes: 6)), 10);
        expect(await rewindAfter(const Duration(days: 2)), 30);
      },
    );

    test('never before the chapter start', () async {
      expect(await rewindAfter(const Duration(days: 2), position: 12), 12);
    });

    test("the user's choices win, Off included", () async {
      expect(await rewindAfter(const Duration(minutes: 6), short: 60), 60);
      expect(await rewindAfter(const Duration(minutes: 6), short: 0), 0);
      expect(await rewindAfter(const Duration(days: 2), long: 5), 5);
    });

    test('the settings offer converter-core choices and defaults', () {
      final options = ResumeRewindOptions.fromCore()!;
      expect(options.options, [0, 5, 10, 15, 30, 60]);
      expect(options.selected(null, RewindLength.short), 10);
      expect(options.selected(17, RewindLength.long), 30);
      expect(options.selected(60, RewindLength.long), 60);
    });
  });

  group('Resuming playback', () {
    late AudioPlayerService player;

    setUp(() async {
      JustAudioPlatform.instance = MockJustAudioPlatform();
      player = AudioPlayerService(
        player: AudioPlayer(
          handleInterruptions: false,
          handleAudioSessionActivation: false,
        ),
      )..currentBookId = 'book';
      await player.setQueue([
        ChapterProgress(
          index: 0,
          name: 'Chapter 0',
          status: 'completed',
          downloadUrl: Uri.file('/fixture/0.mp3').toString(),
        ),
      ]);
      await player.raw.load();
      await player.seek(const Duration(seconds: 20), index: 0);
    });

    tearDown(() => player.dispose());

    test('play steps back by the rewind for the paused position', () async {
      final asked = <double>[];
      player.resumeRewindSeconds = (position) {
        asked.add(position);
        return 5;
      };
      unawaited(player.play());
      await _tick();
      await _tick();
      expect(asked, [20]);
      expect(player.positionSeconds, closeTo(15, 0.5));
    });

    test(
      'no rewind keeps the position, and playing never asks again',
      () async {
        var asked = 0;
        player.resumeRewindSeconds = (_) {
          asked++;
          return 0;
        };
        unawaited(player.play());
        for (var i = 0; i < 5 && !player.isPlaying; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(player.positionSeconds, closeTo(20, 0.5));
        unawaited(player.play());
        await _tick();
        expect(asked, 1);
      },
    );
  });

  for (final locale in [
    const Locale('en'),
    const Locale('pt'),
    const Locale('es'),
  ]) {
    testWidgets(
      'Settings offers both rewinds in ${locale.languageCode} and stores the choices',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        tester.view.physicalSize = const Size(420, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPrefsProvider.overrideWithValue(prefs),
              resumeRewindOptionsProvider.overrideWithValue(_options),
            ],
            child: MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final t = await AppLocalizations.delegate.load(locale);
        final long = find.byKey(const ValueKey('resume-rewind-long'));
        await tester.scrollUntilVisible(long, 300);
        await tester.pumpAndSettle();
        expect(find.text(t.resumeRewindShort), findsOneWidget);
        expect(find.text(t.resumeRewindLong), findsOneWidget);
        expect(find.text(t.resumeRewindFooter), findsOneWidget);
        expect(
          find.descendant(of: long, matching: find.text('30 s')),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(of: long, matching: find.text('30 s')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(t.resumeRewindOff).last);
        await tester.pumpAndSettle();
        expect(MirrorAppSettings(prefs).resumeRewindLongSeconds, 0);
        expect(MirrorAppSettings(prefs).resumeRewindShortSeconds, isNull);
      },
    );
  }

  testWidgets('without converter-core the rewind choices stay hidden', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          resumeRewindOptionsProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('remote-button-mode-choice')),
      300,
    );
    expect(find.byKey(const ValueKey('resume-rewind-short')), findsNothing);
  });
}
