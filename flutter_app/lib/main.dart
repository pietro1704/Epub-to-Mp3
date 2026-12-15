import 'design_system/app_theme.dart';
import 'features/conversion/converter_core_json.dart';
import 'features/library/storage/local_fulltext_cache.dart';
import 'features/playback/background_audio_config.dart';
import 'features/playback/now_playing_leaf.dart';
import 'services/device_log.dart';
import 'services/ui_trace.dart';
import 'services/legal/third_party_licenses.dart';
import 'models/fallback_chapter_name.dart';

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/app_localizations.dart';
import 'features/library/library_screen.dart' show libraryStoreProvider;
import 'screens/root_screen.dart';
import 'features/playback/audio_player_service.dart';
import 'features/playback/desktop_audio_backend.dart';
import 'features/playback/background_audio_handler.dart';
import 'services/app_deep_link.dart';
import 'features/library/incoming_document_service.dart';
import 'features/playback/widget_playback_snapshot.dart';
import 'features/library/storage/offline_cache_eviction.dart';
import 'state/providers.dart';
import 'features/conversion/embedded_converter.dart';
import 'features/conversion/desktop_embedded_converter.dart';
import 'features/conversion/tts_model_adapter_registry.dart';
import 'features/conversion/first_launch_voices.dart';
import 'features/reader/reader_narration_menu.dart'
    show installedNarrationModelIdsProvider;
import 'models/language_order.dart' show systemLocalesProvider;
import 'features/reader/reader_theme_colors.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  UiTrace.instance.keepSemanticsOn();
  UiTrace.instance.startSemanticsSnapshots();
  initializeDesktopAudioBackend(defaultTargetPlatform);
  // Register the Android platform adapter before Riverpod can resolve the
  // embedded converter. Without this registration, opening a book fails with
  // "converter-ffi runtime is not registered" even though the channel exists.
  if (defaultTargetPlatform == TargetPlatform.android) {
    EmbeddedConverterRegistry.register(AndroidEmbeddedConverter());
    final converter = EmbeddedConverterRegistry.current;
    if (converter is AndroidEmbeddedConverter) {
      unawaited(converter.isRuntimeLoaded());
    }
  }
  if (defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.windows) {
    EmbeddedConverterRegistry.register(DesktopEmbeddedConverter());
    TtsModelAdapterRegistry.enableDesktop();
  }
  // Render the shell before any disk/plugin initialization. Android 9 devices
  // must not remain on the launch window while SharedPreferences is opening.
  registerBundledNativeLicenses();
  runApp(const _StartupShell());
  unawaited(DeviceLog.instance.start());
  final prefs = await SharedPreferences.getInstance();

  // Match the native reader's default without changing the shared settings
  // model: existing explicit choices remain untouched, while new installs
  // open books in paginated mode.
  if (!prefs.containsKey('readerLayout')) {
    await prefs.setString('readerLayout', 'paginated');
  }
  final deepLinkStream = defaultTargetPlatform == TargetPlatform.android
      ? const EventChannel('epub_to_mp3/deep_links')
            .receiveBroadcastStream()
            .map((event) => Uri.parse(event as String))
      : const Stream<Uri>.empty();
  final deepLinks = AppDeepLinkService(deepLinkStream);
  final audioStartup = AudioStartupState();
  final sharedPlayer = defaultTargetPlatform == TargetPlatform.android
      ? AudioPlayerService()
      : null;

  // Run LRU+TTL eviction on every app launch (background, best-effort).
  unawaited(OfflineCacheEviction.runEviction());

  runApp(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        audioStartupStateProvider.overrideWith((ref) => audioStartup),
        if (sharedPlayer != null)
          globalAudioPlayerProvider.overrideWithValue(sharedPlayer),
      ],
      child: EpubToMp3App(deepLinks: deepLinks),
    ),
  );

  if (sharedPlayer != null) {
    unawaited(_initializeAndroidAudio(sharedPlayer, prefs, audioStartup));
  }
}

Future<void> _initializeAndroidAudio(
  AudioPlayerService player,
  SharedPreferences prefs,
  AudioStartupState state,
) async {
  try {
    final backgroundAudio = await AudioService.init(
      builder: () => BackgroundAudioHandler(
        player,
        snapshotStore: WidgetPlaybackSnapshotStore(prefs),
        leafResolver: ConverterCoreJson.available
            ? NowPlayingLeafResolver(
                core: ConverterCoreJson.shared,
                loadFulltext: LocalFulltextCache().read,
              )
            : null,
      ),
      config: backgroundAudioConfig(),
    );
    state.attach(backgroundAudio);
  } catch (_) {
    // MediaSession is an enhancement. The in-app player remains available
    // when Android rejects or cannot start the background service.
  }
}

class _StartupShell extends StatelessWidget {
  const _StartupShell();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: Center(child: CircularProgressIndicator())),
    );
  }
}

class EpubToMp3App extends ConsumerStatefulWidget {
  const EpubToMp3App({super.key, required this.deepLinks});

  final AppDeepLinkService deepLinks;

  @override
  ConsumerState<EpubToMp3App> createState() => _EpubToMp3AppState();
}

class _EpubToMp3AppState extends ConsumerState<EpubToMp3App> {
  late final IncomingDocumentService _incomingDocuments;
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<AppDeepLink>? _deepLinkSubscription;

  @override
  void initState() {
    super.initState();
    _incomingDocuments = IncomingDocumentService(
      importCallback: (document) async {
        final library = ref.read(libraryStoreProvider);
        final book = await library.importBook(
          document.path,
          displayFilename: document.displayName,
        );
        ref.read(currentlyReadingBookIdProvider.notifier).set(book.id);
        ref.read(appDestinationProvider.notifier).state = AppDestination.reader;
      },
      // The same snack bar as a failed import from the in-app picker.
      onImportError: (message) => _messengerKey.currentState?.showSnackBar(
        SnackBar(content: Text(message)),
      ),
    );
    _deepLinkSubscription = widget.deepLinks.links.listen(_routeDeepLink);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_incomingDocuments.start());
      unawaited(_installDeviceLanguageVoices());
    });
  }

  /// First launch on Android, Linux and Windows: fetch the ideal Piper voice of each device language (Rust
  /// picks it and enforces the licence rules). Apple clients have their own path.
  Future<void> _installDeviceLanguageVoices() async {
    if (defaultTargetPlatform != TargetPlatform.linux &&
        defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      final locales = ref.read(systemLocalesProvider);
      await runFirstLaunchVoices(
        converter: ref.read(embeddedConverterProvider),
        prefs: ref.read(sharedPrefsProvider),
        root: await ref.read(ttsModelRootProvider.future),
        deviceLanguages: [for (final l in locales) l.toLanguageTag()],
        installedModelIds: (await ref.read(
          installedNarrationModelIdsProvider.future,
        )).toList()..sort(),
        platform: switch (defaultTargetPlatform) {
          TargetPlatform.windows => 'Windows',
          TargetPlatform.android => 'Android',
          _ => 'Linux',
        },
      );
      ref.invalidate(installedNarrationModelIdsProvider);
    } on Object catch (error) {
      debugPrint('First-launch voices skipped: $error');
    }
  }

  @override
  void dispose() {
    unawaited(_incomingDocuments.dispose());
    unawaited(_deepLinkSubscription?.cancel());
    unawaited(widget.deepLinks.dispose());
    super.dispose();
  }

  void _routeDeepLink(AppDeepLink link) {
    if (link.action == AppDeepLinkAction.jobs) {
      ref.read(appDestinationProvider.notifier).state = AppDestination.history;
      return;
    }
    final bookId = link.bookId;
    if (bookId == null ||
        !ref
            .read(libraryStoreProvider)
            .books
            .any((book) => book.id == bookId)) {
      return;
    }
    if (link.action == AppDeepLinkAction.open) {
      ref.read(currentlyReadingBookIdProvider.notifier).set(bookId);
    } else {
      ref.read(currentlyPlayingBookIdProvider.notifier).state = bookId;
    }
    ref.read(appDestinationProvider.notifier).state = AppDestination.reader;
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final settings = ref.watch(settingsProvider);
    // One-shot historical-orphan prune: bookmarks created before the
    // cascade-on-delete wiring (or surviving a manual prefs edit) could
    // reference books that no longer exist in the library. Drop them
    // once per process start so they don't accumulate in SharedPrefs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final library = ref.read(libraryStoreProvider);
      final bookmarks = ref.read(bookmarkStoreProvider);
      bookmarks.pruneOrphans(library.books.map((b) => b.id));
    });
    ref.watch(linuxMprisProvider);
    ref.watch(remoteButtonModeSyncProvider);
    ref.watch(remotePlayStartSyncProvider);
    return MaterialApp(
      scaffoldMessengerKey: _messengerKey,
      onGenerateTitle: (ctx) {
        // Untitled chapters are named in the app language (models carry no context).
        FallbackChapterName.use(AppLocalizations.of(ctx)!);
        return AppLocalizations.of(ctx)!.appTitle;
      },
      theme: AppTheme.forBrightness(Brightness.light),
      darkTheme: AppTheme.forBrightness(Brightness.dark),
      highContrastTheme: AppTheme.forBrightness(
        Brightness.light,
        highContrast: true,
      ),
      highContrastDarkTheme: AppTheme.forBrightness(
        Brightness.dark,
        highContrast: true,
      ),
      themeMode: ReaderThemeColors.themeMode(settings.readerTheme),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const RootScreen(),
    );
  }
}
