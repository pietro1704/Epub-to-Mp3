// Book open screen — mirrors iOS BookOpenView.
//
// Lifecycle:
//   1. Try cached fulltext (instant).
//   2. If no cache: parse EPUB through the selected native/runtime bridge, cache the result.
//   3. On success: render InstantReaderView.
//   4. Audio is NOT auto-started — user taps the global player.
//   5. Android/Linux/Windows conversion runs through the embedded Rust runtime.
//
// This widget is embedded inside the Reader tab (not pushed as a route)
// so the MiniPlayerBar and NavigationBar remain visible.

import '../reader/keep_screen_on.dart';
import '../playback/playing_book.dart';
import 'storage/chapter_layout_switch.dart';
import 'cover_decoder.dart';
import 'whole_book_download.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../settings/storage_pressure.dart';
import '../../l10n/app_localizations.dart';
import '../../models/book_language_corrections.dart';
import '../../models/book_punctuation.dart';
import '../../models/ebook_fulltext.dart';
import '../../screens/book_language_picker.dart';
import '../conversion/desktop_embedded_converter.dart'
    show DesktopEmbeddedConverter;
import '../conversion/book_language_uncertain.dart';
import '../../models/tts_catalog.dart';
import '../../models/tts_preferences.dart';
import '../../models/reader_listening_position.dart';
import '../playback/auto_start_on_open.dart';
import '../playback/listening_schedule.dart';
import '../../models/job_snapshot.dart';
import '../../services/async_load_guard.dart';
import '../playback/audio_player_service.dart';
import '../playback/chapter_duration_estimate.dart';
import '../playback/chapter_preparation.dart';

import '../conversion/local_conversion_job.dart';
import '../conversion/reused_chapter_audio.dart';
import '../conversion/embedded_converter.dart';
import '../conversion/conversion_failure_message.dart';
import '../conversion/rust_playback_conversion.dart';
import '../playback/platform_voice_notice.dart';
import '../reader/narration_switch_policy.dart';
import '../reader/reader_playback_startup.dart';
import '../../services/latency_observation.dart';

import '../playback/playback_first_resource_policy.dart';

import '../playback/resume_position_router.dart';
import '../playback/resume_restoration_guard.dart';
import '../playback/playback_start_chapter.dart';
import '../../state/providers.dart';
import '../reader/instant_reader_view.dart';
import 'library_screen.dart';
import '../conversion/missing_narration_dialog.dart';
import '../playback/playback_narration_resolver.dart';
import '../playback/new_job_narration.dart';
import '../reader/reader_narration_menu.dart'
    show installedNarrationModelIdsProvider;
import '../reader/reader_toc_audio_state.dart' show ReaderDownloadActions;
import '../reader/pdf_reading_audio_map.dart';
import '../reader/reader_toc_rows.dart';
import '../reader/pdf_reader_screen.dart';
import '../playback/playback_window_publisher.dart';

part 'book_content_session.dart';
part '../playback/book_playback_session.dart';
part '../playback/book_playback_resume.dart';
part '../playback/book_player_binding.dart';
part '../playback/book_local_playback_execution.dart';
part '../reader/book_reader_body.dart';

enum _Phase { resolving, ready, error }

class BookOpenScreen extends ConsumerStatefulWidget {
  const BookOpenScreen({super.key, required this.bookId});
  final String bookId;

  @override
  ConsumerState<BookOpenScreen> createState() => _BookOpenScreenState();
}

class _BookOpenScreenState extends ConsumerState<BookOpenScreen>
    with
        BookContentSession,
        BookPlaybackSession,
        BookLocalPlaybackExecution,
        WidgetsBindingObserver {
  Future<void>? _initialLoad;
  KeepScreenOnHold? _keepScreenOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _keepScreenOn = KeepScreenOnHold(
      isEnabled: () => ref.read(settingsProvider).keepScreenOn,
    );
    if (Platform.isAndroid) {
      _platformVoiceSubscription = _platformVoiceSession.listen((engine) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              engine == null
                  ? AppLocalizations.of(context)!.platformVoiceNotice
                  : AppLocalizations.of(context)!
                        .platformVoiceNoticeEngine(engine),
            ),
          ),
        );
      });
    }

    _playbackRequest = () async {
      if (!mounted) return;
      await _startConversion();
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(playbackRequestProvider.notifier).state = _playbackRequest;
      }
    });

    if (!_isPdfBook) {
      final coldOpen =
          ref.read(currentlyReadingBookIdProvider.notifier).launchValue ==
              widget.bookId &&
          AutoStartOnOpen.takeColdOpen();
      final loaded = _initialLoad = _load();
      if (coldOpen) unawaited(loaded.then((_) => _autoResumeOnOpen()));
    }
    // Settings changed while listening: the audio still to come follows them.
    ref.listenManual<TtsPreferences>(
      settingsProvider.select((settings) => settings.ttsPreferences),
      (before, after) {
        if (mounted &&
            before != null &&
            narrationSettingsChanged(before, after)) {
          unawaited(_narrationSettingsChanged());
        }
      },
    );
    // Library "Download whole book" on a converted book: keep every chapter offline from here.
    ref.listenManual<String?>(wholeBookDownloadRequestProvider, (_, bookId) {
      if (bookId != widget.bookId) return;
      ref.read(wholeBookDownloadRequestProvider.notifier).state = null;
      unawaited(
        (_initialLoad ?? Future<void>.value()).then((_) {
          if (mounted) return _downloadAllAudio();
        }),
      );
    }, fireImmediately: true);
  }

  @override
  void didUpdateWidget(covariant BookOpenScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId) {
      _platformVoiceSession.end();
      _cancelConversion(nextBookId: widget.bookId);
      _initialLoad = _load();
    }
  }

  @override
  void dispose() {
    _finishChapterPreparation(false);
    _playbackStartup.invalidate();
    _localConversionGeneration++;
    _stopPlaybackOnDispose();
    _platformVoiceSubscription?.cancel();
    _keepScreenOn?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _chapterIndexSub?.cancel();
    _chapterIndexSub = null;
    _positionSub?.cancel();
    _positionSub = null;
    _closePlaybackWindowChanges();
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    _resourcePolicy.recordMemoryPressure();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (_, _) => _keepScreenOn?.refresh());
    return _buildBody(context);
  }

  Widget _buildBody(BuildContext context) => _BookReaderBody(
    bookId: widget.bookId,
    phase: _phase,
    errorMessage: _errorMessage,
    fulltext: _fulltext,
    localJob: _localJob,
    resourcePolicy: _resourcePolicy,
    isConverting: _isConverting,
    playableChapters: _playableChapters,
    onRetry: _load,
    onListeningPosition: (position) => _readerListeningPosition = position,
    onNarrationChanged: _narrationModelChanged,
    onListenFrom: _listenFrom,
    downloadActions: ReaderDownloadActions(
      downloadAll: _downloadAllAudio,
      cancel: _cancelAudioDownloads,
      retryFrom: _retryFailedAudio,
      downloadChapter: _retryFailedAudio,
      removeChapter: _removeChapterAudio,
    ),
  );
}
