part of 'providers.dart';

// Shared audio player, playback session and background audio state.

class AudioStartupState extends ChangeNotifier {
  BackgroundAudioHandler? handler;

  void attach(BackgroundAudioHandler value) {
    handler = value;
    notifyListeners();
  }
}

final syncEngineProvider = Provider.family<SyncEngine, String>((ref, jobId) {
  final settings = ref.watch(settingsProvider);
  final engine = SyncEngine(wpm: settings.wpm);
  ref.onDispose(engine.dispose);
  return engine;
});

/// Drives `currentSentenceId` from the player position stream.
final currentSentenceProvider = StreamProvider.family<String?, String>((
  ref,
  jobId,
) {
  final engine = ref.watch(syncEngineProvider(jobId));
  return engine.currentSentence;
});

/// The book whose audio is actively playing/paused. Ephemeral (not persisted).
final StateProvider<String?> currentlyPlayingBookIdProvider =
    StateProvider<String?>((ref) => ref.watch(currentlyReadingBookIdProvider));

/// Starts local conversion when the persistent player is pressed before the
/// book has any playable audio queued.
final playbackRequestProvider = StateProvider<Future<void> Function()?>(
  (ref) => null,
);

/// Paces local synthesis while the app is backgrounded (see
/// [BackgroundPacingController]).
final backgroundPacingProvider = Provider<BackgroundPacingController>((ref) {
  // Captured now: a provider cannot be read while it is being disposed.
  final converter = ref.read(embeddedConverterProvider);
  final controller = BackgroundPacingController(
    converter: () => converter,
    backgroundPercent: BackgroundPacingController.defaultBackgroundPercentFor(
      defaultTargetPlatform,
    ),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// The resume rewind choices of the playback settings; null hides them.
final resumeRewindOptionsProvider = Provider<ResumeRewindOptions?>(
  (ref) => ResumeRewindOptions.fromCore(),
);

final playbackResumePersistenceProvider = Provider<PlaybackResumePersistence>((
  ref,
) {
  var currentBookId = ref.read(currentlyPlayingBookIdProvider);
  ref.listen<String?>(currentlyPlayingBookIdProvider, (_, next) {
    currentBookId = next;
  });
  final persistence = PlaybackResumePersistence(
    player: ref.watch(globalAudioPlayerProvider),
    preferences: ref.watch(sharedPrefsProvider),
    bookId: () => currentBookId,
  );
  ref.onDispose(persistence.dispose);
  return persistence;
});

/// Singleton audio player for on-device playback. Not keyed by jobId — this
/// Flutter app runs everything locally, so one player instance suffices.
/// Typed as the interface so tests can substitute a fake player.
final globalAudioPlayerProvider = Provider<AudioPlayerInterface>((ref) {
  final settings = ref.read(settingsProvider);
  final p = AudioPlayerService();
  // The general speed applies from the start; a book then brings its own.
  unawaited(p.setSpeed(settings.audioRate));
  p.seekForwardSeconds = settings.seekForwardSeconds;
  p.seekBackwardSeconds = settings.seekBackwardSeconds;
  // Read when playback resumes: the preferences are not needed to build the player.
  p.resumeRewindSeconds = (position) {
    final bookId = p.currentBookId;
    if (bookId == null) return 0;
    try {
      final current = ref.read(settingsProvider);
      return ResumeRewind(preferences: ref.read(sharedPrefsProvider)).seconds(
        bookId,
        position,
        microSeconds: current.resumeRewindMicroSeconds,
        shortSeconds: current.resumeRewindShortSeconds,
        longSeconds: current.resumeRewindLongSeconds,
      );
    } on Object catch (error) {
      debugPrint('Resume rewind skipped: $error');
      return 0;
    }
  };
  ref.listen(
    settingsProvider.select(
      (settings) => (settings.seekForwardSeconds, settings.seekBackwardSeconds),
    ),
    (_, intervals) {
      p.seekForwardSeconds = intervals.$1;
      p.seekBackwardSeconds = intervals.$2;
    },
  );
  ref.listen(settingsProvider.select((settings) => settings.audioRate), (
    _,
    rate,
  ) {
    // The book being played may have its own speed; the default then waits.
    final bookId = p.currentBookId;
    final own = bookId == null
        ? null
        : ref.read(bookReadingOverridesProvider(bookId)).audioRate;
    p.setSpeed(own ?? rate);
  });
  ref.onDispose(p.dispose);
  return p;
});

/// Applies a speed picked in a player menu and keeps it: for the open book, else as the general one.
Future<void> pickPlaybackSpeed(
  WidgetRef ref,
  AudioPlayerInterface player,
  double speed,
) => choosePlaybackSpeed(
  speed: speed,
  bookId: player.currentBookId,
  applyToPlayer: player.setSpeed,
  writeBookSpeed: (id, value) => ref
      .read(bookReadingOverridesProvider(id).notifier)
      .setPlaybackSpeed(value),
  writeGeneralSpeed: ref.read(settingsProvider.notifier).setAudioRate,
);

/// Immutable playback state consumed by every Flutter playback surface.
final playbackCoordinatorProvider = Provider<PlaybackCoordinator>((ref) {
  final coordinator = PlaybackCoordinator(ref.watch(globalAudioPlayerProvider));
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

/// Android MediaSession adapter. Null on desktop/iOS and in host tests.
final audioStartupStateProvider = ChangeNotifierProvider<AudioStartupState>(
  (ref) => AudioStartupState(),
);

final backgroundAudioHandlerProvider = Provider<BackgroundAudioHandler?>(
  (ref) => ref.watch(audioStartupStateProvider).handler,
);

/// Keeps the MediaSession in the user's remote-button mode (REMOTE-BUTTON-MODE): what the
/// next/previous buttons of a car, headphones or the lock screen do. Watched by the app root.
final remoteButtonModeSyncProvider = Provider<void>((ref) {
  final handler = ref.watch(backgroundAudioHandlerProvider);
  if (handler == null) return;
  handler.remoteButtonMode = ref.read(settingsProvider).remoteButtonMode;
  ref.listen(settingsProvider.select((settings) => settings.remoteButtonMode), (
    _,
    mode,
  ) {
    handler.remoteButtonMode = mode;
  });
});

/// Remote Play with nothing queued starts the narration through the same request as the mini
/// player (begin/finish the initial audio request around it). Watched by the app root.
final remotePlayStartSyncProvider = Provider<void>((ref) {
  final handler = ref.watch(backgroundAudioHandlerProvider);
  if (handler == null) return;
  handler.startNarration = () async {
    final request = ref.read(playbackRequestProvider);
    if (request == null) return;
    final coordinator = ref.read(playbackCoordinatorProvider);
    coordinator.beginInitialAudioRequest();
    try {
      await request();
    } finally {
      coordinator.finishInitialAudioRequest();
    }
  };
  handler.onRemoteJump = () {
    // Follow audio off: the reader stays where it is, like the iOS switch.
    final settings = ref.read(
      readerSettingsProvider(ref.read(currentlyReadingBookIdProvider)),
    );
    if (settings.readerAutoScroll) {
      ref.read(readerPairRequestProvider.notifier).state++;
    }
  };
  ref.onDispose(() {
    handler.startNarration = null;
    handler.onRemoteJump = null;
  });
});

/// Linux desktop transport (MPRIS): the same handler as the Android MediaSession, attached so the
/// mini player publishes its metadata, plus the session-bus service `playerctl` talks to.
final linuxMprisProvider = Provider<MprisService?>((ref) {
  if (defaultTargetPlatform != TargetPlatform.linux) return null;
  final startup = ref.read(audioStartupStateProvider);
  if (startup.handler != null) return null;
  final handler = BackgroundAudioHandler(
    ref.watch(globalAudioPlayerProvider),
    leafResolver: ConverterCoreJson.available
        ? NowPlayingLeafResolver(
            core: ConverterCoreJson.shared,
            loadFulltext: ref.read(localFulltextCacheProvider).read,
          )
        : null,
  );
  // Attaching notifies listeners: never while this provider is still building.
  Future.microtask(() => startup.attach(handler));
  final service = MprisService(handler);
  unawaited(service.start());
  ref.onDispose(service.stop);
  return service;
});
