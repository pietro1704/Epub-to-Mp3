import '../features/playback/measured_playback_binding.dart';
import '../features/playback/measured_speech_alignment.dart';
import 'reader_reserved_system_insets.dart';
import 'reader_search_overlay.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/app_settings.dart' show ReadingPositionSettings;
import '../models/ebook_fulltext.dart';
import '../services/playback/audio_player_service.dart';
import '../services/playback/sentence_sync_coordinator.dart';
import '../services/playback/sync_engine.dart';
import '../services/reader/reading_position_saver.dart';
import '../state/providers.dart';

import '../features/reader/reader_opening_chapter.dart';
import '../models/reader_listening_position.dart';
import '../models/tts_preferences.dart';
import '../services/reader/narration_switch_policy.dart';
import 'reader_narration_menu.dart';
import '../screens/reading_preferences_screen.dart';
import 'reader_theme_colors.dart';
import 'reader_view.dart';
import '../features/reader/note_sheet_sizing.dart';
import '../features/reader/reader_link_resolver.dart';

import 'package:url_launcher/url_launcher.dart';

import 'reader_toc_rows.dart';
import 'reader_toc_audio_state.dart';
part 'instant_reader_tools.dart';

typedef Chapter = FulltextChapter;

class InstantReaderView extends ConsumerStatefulWidget {
  final EbookFulltext fulltext;
  final void Function(int chapter, int? offset)? onVisibleTextOffset;
  final int initialChapterIndex;
  final AudioPlayerInterface? player;
  final String? activeSentenceId;
  final Uint8List? coverArt;
  final String? bookId;
  final Future<void> Function(
    TtsSelection selection,
    ReaderListeningPosition? sentence,
  )?
  onNarrationChanged;

  /// Starts listening at a position chosen with "Play from here".
  final Future<void> Function(ReaderListeningPosition position)? onListenFrom;

  /// Download, cancel and retry of the book's chapter audio (contents menu).
  final ReaderDownloadActions? downloadActions;

  const InstantReaderView({
    super.key,
    required this.fulltext,
    this.onVisibleTextOffset,
    this.initialChapterIndex = 0,
    this.player,
    this.activeSentenceId,
    this.coverArt,
    this.bookId,
    this.onNarrationChanged,
    this.onListenFrom,
    this.downloadActions,
  });

  @override
  ConsumerState<InstantReaderView> createState() => _InstantReaderViewState();
}

class _InstantReaderViewState extends ConsumerState<InstantReaderView> {
  late int _currentChapterIndex;
  bool _chromeVisible = true;
  int _visibleTextOffset = 0;
  ReadingPositionSaver? _positionSaver;
  int? _requestedSourceOffset;
  int _contentsJumpCount = 0;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<String?>? _sentenceSub;
  SentenceSyncCoordinator? _sentenceSync;
  String? _liveSentenceId;
  final ReaderPageProbe _pageProbe = ReaderPageProbe();

  /// Paused narration keeps its sentence painted (it marks where it resumes) and
  /// drops it on a seek, like the measured path and the Apple reader.
  bool _sentenceReleased = false;
  double _heldSeconds = 0;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<int?>? _indexSub;

  /// The playing chapter the page already moved to: only a change moves it again,
  /// so a chapter the user browsed to survives pause and resume.
  int? _followedChapter;
  MeasuredPlaybackBinding? _measuredBinding;
  StreamSubscription<TextRange?>? _measuredSubscription;
  TextRange? _measuredRange;
  Object? _measuredIdentity;
  StreamSubscription<int?>? _anchorSubscription;
  String? _anchoredSentenceId;
  FulltextChapter? _spansChapter;
  List<SentenceSpan> _spans = const [];

  /// A highlight change rebuilds the reader; the split is O(chapter), so it is kept per chapter.
  List<SentenceSpan> _sentenceSpans(FulltextChapter chapter) {
    if (!identical(_spansChapter, chapter)) {
      _spansChapter = chapter;
      _spans = chapter.splitSentences();
    }
    return _spans;
  }

  void _bindMeasuredPlayback(FulltextChapter chapter) {
    final identity = (
      widget.bookId,
      chapter.index,
      chapter.text,
      widget.player,
    );
    if (identity == _measuredIdentity) return;
    _measuredIdentity = identity;
    // Writes the offset the user stopped at, still waiting for its debounce.
    unawaited(_positionSaver?.dispose());
    _measuredBinding?.dispose();
    _measuredSubscription?.cancel();
    _anchorSubscription?.cancel();
    _measuredRange = null;
    _anchoredSentenceId = null;
    final player = widget.player;
    if (player == null) return;
    final binding = MeasuredPlaybackBinding(
      player: player,
      bookId: widget.bookId ?? '',
      // The audio queue names chapters by their place in the book.
      chapterIndex: widget.fulltext.chapters.indexOf(chapter),
      source: chapter.text,
    );
    _measuredBinding = binding;
    _measuredSubscription = binding.changes.listen((range) {
      if (mounted) setState(() => _measuredRange = range);
    });
    _anchorSubscription = binding.anchoredOffsets.listen((offset) {
      if (!mounted) return;
      final id = offset == null
          ? null
          : sentenceIdAtSourceOffset(chapter, _sentenceSpans(chapter), offset);
      if (id != _anchoredSentenceId) setState(() => _anchoredSentenceId = id);
    });
    binding.update(player.positionSeconds);
  }

  void _update(VoidCallback update) => setState(update);

  @override
  void initState() {
    super.initState();
    // Opening a book shows the chrome. A provider cannot change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(readerChromeVisibleProvider.notifier).state = true;
      // The previous book may have left the system bars hidden.
      _applySystemChrome();
    });
    final settings = ref.read(settingsProvider);
    final bookId = widget.bookId;
    if (bookId != null) {
      _positionSaver = ReadingPositionSaver(
        settings: settings,
        bookId: bookId,
        chapterCount: widget.fulltext.chapters.length,
      );
    }
    _currentChapterIndex = readerOpeningChapter(
      savedChapter: bookId == null ? null : settings.savedChapterIndex(bookId),
      initialChapterIndex: widget.initialChapterIndex,
      firstReadable: _firstReadableIndex,
      chapterCount: widget.fulltext.chapters.length,
    );
    // Slice 25: wire the SyncEngine so the read-along surface shipped
    // through book_open_screen → InstantReaderView gets the same
    // sentence-level highlight that the retired player-reader screen had.
    _wireSentenceSync();
    // A cover tap that opened this reader leaves its request pending.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _applyPlaybackJump(ref.read(readerPlaybackJumpProvider));
    });
  }

  void _wireSentenceSync() {
    final player = widget.player;
    final id = widget.bookId;
    if (player == null || id == null) return;
    // Initial coordinator + position subscription. The build() pass
    // below ref.watches `syncEngineProvider(id)` and rebinds the
    // coordinator + re-attaches the sentence stream whenever the
    // engine instance changes (e.g. settings.wpm edited mid-playback).
    final engine = ref.read(syncEngineProvider(id));
    _sentenceSync = SentenceSyncCoordinator(engine);
    _positionSub = player.position.listen((pos) {
      if (!mounted) return;
      final seconds = pos.inMilliseconds / 1000.0;
      _followPlayingChapter();
      // A new queue changes no widget state, so nothing else would load it.
      _loadSentenceSync();
      _sentenceSync?.updatePosition(seconds);
      if (player.isPlaying) {
        _heldSeconds = seconds;
      } else if (!_sentenceReleased && (seconds - _heldSeconds).abs() > 0.25) {
        setState(() => _sentenceReleased = true);
      }
    });
    _playingSub = player.playing.listen((playing) {
      if (!mounted || !playing) return;
      _followPlayingChapter();
      _heldSeconds = player.positionSeconds;
      if (_sentenceReleased) setState(() => _sentenceReleased = false);
    });
    // A new queue can start on another chapter without a position tick.
    _indexSub = player.currentIndex.listen((_) => _followPlayingChapter());
    _attachSentenceStream(engine);
  }

  void _loadSentenceSync() {
    _sentenceSync?.loadIfChanged(
      fulltext: widget.fulltext,
      playableChapters: widget.player?.chapters ?? const [],
      playableIndex: widget.player?.currentIndexValue ?? -1,
    );
  }

  void _followPlayingChapter() {
    final player = widget.player;
    if (!mounted ||
        player == null ||
        !player.isPlaying ||
        player.currentBookId != widget.bookId ||
        !ref.read(settingsProvider).readerAutoScroll) {
      return;
    }
    final index = player.currentIndexValue;
    if (index == null) return;
    final queue = player.chapterIndexForPlayerIndex(index);
    if (queue < 0 || queue >= player.chapters.length) return;
    // The audio queue names chapters by their place in the book.
    final playing = player.chapters[queue].index;
    if (playing < 0 || playing >= widget.fulltext.chapters.length) return;
    // The reader opened another chapter by hand: following waits to be asked.
    if (_followedChapter != null && _currentChapterIndex != _followedChapter) {
      _publishLeftPlayingChapter(playing != _currentChapterIndex);
      if (playing != _currentChapterIndex) return;
      _followedChapter = playing;
    }
    _publishLeftPlayingChapter(false);
    if (playing == _followedChapter) return;
    _followedChapter = playing;
    if (playing == _currentChapterIndex) return;
    setState(() {
      _currentChapterIndex = playing;
      _requestedSourceOffset = null;
      _visibleTextOffset = 0;
    });
    _savePosition();
  }

  void _publishLeftPlayingChapter(bool left) {
    final away = ref.read(readerLeftPlayingChapterProvider.notifier);
    if (away.state != left) away.state = left;
  }

  /// Back to following: the narrated chapter, even with following switched off.
  void _resumeFollowing() {
    _followedChapter = null;
    _publishLeftPlayingChapter(false);
    final player = widget.player;
    final index = player?.currentIndexValue;
    if (player == null ||
        index == null ||
        player.currentBookId != widget.bookId) {
      return;
    }
    final queue = player.chapterIndexForPlayerIndex(index);
    if (queue < 0 || queue >= player.chapters.length) return;
    final playing = player.chapters[queue].index;
    if (playing == _currentChapterIndex ||
        playing < 0 ||
        playing >= widget.fulltext.chapters.length) {
      return;
    }
    _followedChapter = playing;
    setState(() {
      _currentChapterIndex = playing;
      _requestedSourceOffset = null;
      _visibleTextOffset = 0;
    });
    _savePosition();
  }

  void _attachSentenceStream(SyncEngine engine) {
    _sentenceSub?.cancel();
    _sentenceSub = engine.currentSentence.listen((id) {
      if (!mounted) return;
      if (id != _liveSentenceId) {
        setState(() => _liveSentenceId = id);
      }
    });
  }

  @override
  void dispose() {
    _measuredBinding?.dispose();
    _measuredSubscription?.cancel();
    _anchorSubscription?.cancel();
    _positionSub?.cancel();
    _playingSub?.cancel();
    _indexSub?.cancel();
    _sentenceSub?.cancel();
    // Always restore the system chrome when leaving the reader so other
    // screens are not left in immersive mode.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _applySystemChrome() {
    // Apple-Books-style chrome toggle mirrors the iOS
    // `ChromeVisibilityModifier.statusBarHidden(!visible)` behaviour:
    // the status bar AND the navigation bar both disappear when the
    // user hides the reader chrome via a centre tap. `manual` mode
    // with an explicit overlay list is the only way to guarantee
    // BOTH bars stay hidden on Android — `SystemUiMode.immersive`
    // re-shows the navigation bar on the first edge swipe and
    // `edgeToEdge` keeps both bars visible. User-reported on
    // Android 2026-05-22: "deve esconder top e bottom bar tb, como
    // no iOS."
    if (_chromeVisible) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    } else {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const <SystemUiOverlay>[],
      );
    }
  }

  void _setChromeVisible(bool visible) {
    if (_chromeVisible == visible) return;
    setState(() => _chromeVisible = visible);
    ref.read(readerChromeVisibleProvider.notifier).state = visible;
    _applySystemChrome();
  }

  int get _firstReadableIndex {
    final idx = widget.fulltext.chapters.indexWhere(
      (c) => c.text.trim().isNotEmpty,
    );
    return idx >= 0 ? idx : 0;
  }

  Chapter? _resolveChapter(int index) {
    final chapters = widget.fulltext.chapters;
    if (chapters.isEmpty) return null;

    // The backend's chapter index is a stable identifier, not a guaranteed
    // zero-based array offset. Prefer the actual array position here: the
    // reader advances through the complete payload, including short front
    // matter, and must not reinterpret position 1 as chapter index 1.
    final clamped = index.clamp(0, chapters.length - 1).toInt();
    return chapters[clamped];
  }

  void _openLink(String? href, FulltextChapter chapter) {
    final destination = ReaderLinkResolver.destination(
      href,
      currentChapter: chapter,
      chapters: widget.fulltext.chapters,
    );
    switch (destination) {
      case ReaderLinkExternal(:final uri):
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      case ReaderLinkChapter(:final position, :final fragment):
        final target = widget.fulltext.chapters[position];
        final anchors = target.anchors;
        final offset = fragment == null ? null : anchors?[fragment];
        if (fragment != null && anchors != null && offset == null) {
          // The book records every element id of the chapter: an id it lacks is a broken link.
          _noticeBrokenLink();
          return;
        }
        unawaited(
          _previewLink(
            target,
            position,
            offset,
            targetIsNote: linkLeadsToNote(chapter, href),
          ),
        );
      case ReaderLinkUnresolved():
        _noticeBrokenLink();
    }
  }

  final _messenger = GlobalKey<ScaffoldMessengerState>();

  void _noticeBrokenLink() {
    _messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.readerLinkUnavailable),
      ),
    );
  }

  Future<void> _previewLink(
    FulltextChapter target,
    int position,
    int? offset, {
    required bool targetIsNote,
  }) async {
    final preview = notePreviewText(target, offset);
    // A same-chapter note needs no jump; a note elsewhere or a plain cross-reference keeps it.
    final offersJump = noteShowsJump(
      originPosition: _currentChapterIndex,
      targetPosition: position,
      targetIsNote: targetIsNote,
    );
    final screenHeight = MediaQuery.sizeOf(context).height;
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: noteSheetMaxHeight(screenHeight)),
      builder: (sheet) => SafeArea(
        child: Padding(
          key: const ValueKey('reader-note-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                target.displayTitle,
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(child: SingleChildScrollView(child: Text(preview))),
              if (offersJump) ...[
                const SizedBox(height: 12),
                FilledButton(
                  key: const ValueKey('reader-link-preview-go'),
                  onPressed: () => Navigator.of(sheet).pop(true),
                  child: Text(
                    AppLocalizations.of(sheet)!.readerLinkGoToPosition,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;
    setState(() {
      _currentChapterIndex = position;
      _requestedSourceOffset = offset;
    });
    _savePosition();
  }

  bool advanceToNextChapter() {
    final next = _currentChapterIndex + 1;
    if (next >= widget.fulltext.chapters.length) {
      return false;
    }
    setState(() => _currentChapterIndex = next);
    _savePosition();
    return true;
  }

  bool returnToPreviousChapter() {
    if (_currentChapterIndex <= 0) return false;
    setState(() {
      _currentChapterIndex -= 1;
      _requestedSourceOffset = null;
    });
    _savePosition();
    return true;
  }

  void _savePosition() {
    _positionSaver?.chapterChanged(_currentChapterIndex);
  }

  void _showReaderSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReadingPreferencesScreen(bookId: widget.bookId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(readerPairRequestProvider, (_, _) => _resumeFollowing());
    // A request raised while this reader is already open for the same book.
    ref.listen(
      readerPlaybackJumpProvider,
      (_, request) => _applyPlaybackJump(request),
    );
    final settings = ref.watch(readerSettingsProvider(widget.bookId));
    final chapter = _resolveChapter(_currentChapterIndex);
    // Slice 25: re-prime the sentence-sync engine for the resolved
    // chapter whenever it changes. loadIfChanged is idempotent on
    // identical inputs so calling it from build is safe. Slice 30:
    // also watch `syncEngineProvider` here so the coordinator
    // rebinds + the sentence stream is re-attached whenever the
    // provider hands us a fresh engine instance (e.g. settings.wpm
    // changed mid-playback). Without the rebind the cached
    // coordinator wrote to a disposed engine and the highlight
    // silently froze.
    if (_sentenceSync != null && chapter != null) {
      final id = widget.bookId;
      if (id != null) {
        final engine = ref.watch(syncEngineProvider(id));
        if (!identical(engine, _sentenceSync!.engine)) {
          _sentenceSync!.rebindIfEngineChanged(engine);
          _attachSentenceStream(engine);
        }
      }
      _loadSentenceSync();
    }
    if (chapter == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(
              AppLocalizations.of(context)!.noContentAvailable,
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
      );
    }
    final player = widget.player;
    final queueIndex = player?.currentIndexValue == null
        ? -1
        : player!.chapterIndexForPlayerIndex(player.currentIndexValue!);
    final ownsHighlight =
        player != null &&
        player.currentBookId == widget.bookId &&
        queueIndex >= 0 &&
        queueIndex < player.chapters.length &&
        player.chapters[queueIndex].index ==
            widget.fulltext.chapters.indexOf(chapter);
    _bindMeasuredPlayback(chapter);
    final spans = _sentenceSpans(chapter);
    final bg = ReaderThemeColors.background(
      settings.readerTheme,
      custom: settings.readerCustomColors,
    );
    final fg = ReaderThemeColors.foreground(
      settings.readerTheme,
      custom: settings.readerCustomColors,
    );

    // The reader owns its messenger and scaffold: the broken-link notice must show on
    // the page itself, not in a scaffold that the page colour or an outer route covers.
    return ScaffoldMessenger(
      key: _messenger,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: ColoredBox(
          // The hidden bars keep their space; it shows the page colour, not the scaffold.
          color: bg,
          child: ReaderReservedSystemInsets(
            visible: _chromeVisible,
            child: Column(
              children: [
                // Toolbar with settings button. Hidden when the chrome is off, but it
                // keeps its space: the page area never moves or resizes (Pietro's rule).
                Visibility(
                  visible: _chromeVisible,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Container(
                    color: bg,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: SafeArea(
                      bottom: false,
                      child: LayoutBuilder(
                        builder: (context, bar) => Row(
                          children: [
                            BackButton(
                              color: fg,
                              onPressed: () =>
                                  ref
                                          .read(appDestinationProvider.notifier)
                                          .state =
                                      AppDestination.library,
                            ),
                            Expanded(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  widget.fulltext.bookTitle ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: fg,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                            ),
                            ReaderNarrationMenu(
                              bookId: widget.bookId,
                              onChanged: widget.onNarrationChanged,
                              currentSentence: _liveSentencePosition,
                              toolbarBuilder: (openVoicePicker) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ..._chromeTools(
                                    chapter,
                                    fg,
                                    bar.maxWidth,
                                    openVoicePicker,
                                  ),
                                  ReaderToolsMenu(
                                    color: fg,
                                    entries: _menuEntries(
                                      chapter,
                                      bar.maxWidth,
                                      openVoicePicker,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                Expanded(
                  child: ReaderView(
                    key: ValueKey((
                      _currentChapterIndex,
                      _requestedSourceOffset,
                      _contentsJumpCount,
                    )),
                    initialSourceOffset:
                        _requestedSourceOffset ??
                        settings.savedSourceOffset(
                          widget.bookId,
                          _currentChapterIndex,
                        ),
                    bookId: widget.bookId,
                    chapterPosition: _currentChapterIndex,
                    onLinkTap: (href) => _openLink(href, chapter),
                    onPlayFromHere: widget.onListenFrom == null
                        ? null
                        : (utf16) => _playFromHere(chapter, utf16),
                    pageProbe: _pageProbe,
                    onVisibleTextOffset: (offset) {
                      _visibleTextOffset = offset ?? _visibleTextOffset;
                      final book = widget.bookId;
                      if (book != null && offset != null) {
                        _positionSaver?.offsetChanged(
                          _currentChapterIndex,
                          offset,
                        );
                      }
                      widget.onVisibleTextOffset?.call(
                        widget.fulltext.chapters.indexOf(chapter),
                        offset,
                      );
                    },
                    chapter: chapter,
                    measuredHighlight: _measuredRange,
                    spans: spans,
                    // Live sentence id (driven by SyncEngine + position stream
                    // through slice 25) takes precedence over the static prop.
                    // A streamed chunk anchor beats the words-per-minute estimate; the
                    // binding already limits it to this chapter and drops it on a seek.
                    currentSentenceId:
                        _anchoredSentenceId ??
                        (ownsHighlight && !_sentenceReleased
                            ? _liveSentenceId ?? widget.activeSentenceId
                            : null),
                    onAdvanceChapter: advanceToNextChapter,
                    onPreviousChapter: returnToPreviousChapter,
                    onCenterTap: () => _setChromeVisible(!_chromeVisible),
                    onAutoHideChrome: () => _setChromeVisible(false),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
