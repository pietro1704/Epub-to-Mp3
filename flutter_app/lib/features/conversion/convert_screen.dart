import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart' as just_audio;

import 'converter_core_json.dart' show ConverterCoreJson;
import 'ready_chapters.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import '../../models/language_model_resolution.dart';
import '../playback/playback_narration_resolver.dart';
import 'package:flutter/services.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../library/storage/chapter_layout_switch.dart';
import '../library/storage/library_store.dart' show LibraryStore;
import 'conversion_failure_message.dart';
import 'manual_conversion_output.dart';
import '../playback/platform_voice_notice.dart';
import 'embedded_converter.dart';
import '../library/library_screen.dart' show libraryStoreProvider;
import '../../screens/active_voice_line.dart';

import '../../state/providers.dart';
import 'conversion_queue.dart';
import '../../l10n/app_localizations.dart';
import 'pdf_ocr_preparer.dart';
import '../../models/tts_preferences.dart';

import '../library/chapter_range_picker.dart';
import 'conversion_options_section.dart';
import 'conversion_request.dart';
import 'convert_queue_section.dart';
import 'manual_conversion_actions.dart';
import 'manual_conversion_inputs.dart';
import 'manual_conversion_progress.dart';

export 'conversion_options_section.dart' show ConversionOptionsSection;
export 'conversion_request.dart' show ConversionRequest, ConversionStarter;
export 'manual_conversion_actions.dart' show ManualConversionActions;
export 'manual_conversion_progress.dart' show ManualConversionProgress;

class ConvertScreen extends ConsumerStatefulWidget {
  const ConvertScreen({
    super.key,
    this.initialFilePath,
    this.startConversion,
    this.cancelConversion,
  });

  final String? initialFilePath;
  final ConversionStarter? startConversion;

  /// Cancels the job begun by [startConversion]; the embedded converters cancel their own job.
  final Future<void> Function()? cancelConversion;

  @override
  ConsumerState<ConvertScreen> createState() => _ConvertScreenState();
}

class _ConvertScreenState extends ConsumerState<ConvertScreen> {
  late String? _filePath = widget.initialFilePath;
  List<TtsSelection> _usedSelections = const [];
  String _engine = 'preferences';
  bool _allowSecondary = false;
  String _voice = 'pt-BR-AntonioNeural';
  String _language = '';
  final _rangeController = TextEditingController();
  bool _includeCover = true;
  bool _normalizeAudio = true;
  bool _clearCache = false;
  bool _forceReprocess = false;
  SilenceTrim? _silenceTrim;
  bool _submitting = false;
  String? _jobId;
  bool _cancelling = false;
  bool _pausing = false;
  String? _activeQueueEntryId;
  int _runToken = 0;
  String? _completedBookId;
  String? _completedPath;
  String? _error;
  String? _historyError;
  final _voiceSession = PlatformVoiceNoticeSession();
  StreamSubscription<dynamic>? _voiceSubscription;
  CancellableEmbeddedConverter? _activeConverter;
  bool _activeConverterIsAndroid = false;
  String? _activeNativeOutputPath;
  Timer? _voicePoll;
  String? _runningLog;
  just_audio.AudioPlayer? _chapterPlayer;

  List<ReadyChapter> get _readyChapters {
    final log = _runningLog;
    final core = ConverterCoreJson.sharedIfAvailable;
    if (log == null || core == null) return const [];
    return readyChaptersFromLog(log, core.conversionChapterProgress);
  }

  /// Plays a finished chapter; the conversion keeps running in the Rust core.
  Future<void> _playChapter(String audioPath) async {
    final player = _chapterPlayer ??= just_audio.AudioPlayer();
    await player.setFilePath(audioPath);
    await player.play();
  }

  int _skippedPages = 0;
  List<String>? _chapterLabels;

  /// The range picker lists the chosen book's chapters, as Rust indexes and names them.
  Future<void> _refreshChapterLabels() async {
    final path = _filePath;
    if (_chapterLabels != null) setState(() => _chapterLabels = null);
    if (path == null) return;
    List<String> labels;
    try {
      labels = await ref.read(chapterLabelsLoaderProvider)(path);
    } catch (_) {
      // An unreadable book keeps the picker disabled; the range field still works.
      labels = const [];
    }
    if (!mounted || _filePath != path) return;
    setState(() => _chapterLabels = labels);
  }

  /// PDF pages without selectable text are left out of the narration; the person is told how
  /// many, like on the iPhone. An unreadable book reports its own error through the conversion.
  Future<void> _refreshSkippedPages() async {
    final path = _filePath;
    if (_skippedPages != 0) setState(() => _skippedPages = 0);
    if (path == null || !path.toLowerCase().endsWith('.pdf')) return;
    try {
      final book = await ref
          .read(embeddedConverterProvider)
          .parse(inputPath: path);
      if (!mounted || _filePath != path) return;
      setState(() => _skippedPages = book.skippedPages);
    } catch (_) {
      // Nothing to report; the conversion itself surfaces any real failure.
    }
  }

  bool get _usesEmbeddedConversion =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshSkippedPages();
        _refreshChapterLabels();
      }
    });
    if (defaultTargetPlatform == TargetPlatform.android) {
      _voiceSubscription = _voiceSession.listen((engine) {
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _takeRequestedBook(ref.read(manualDownloadRequestProvider));
    });
  }

  /// "Convert entire book" in the library puts the book in this form; the conversion starts
  /// only when the person asks for it.
  void _takeRequestedBook(String? requested) {
    if (requested == null) return;
    ref.read(manualDownloadRequestProvider.notifier).state = null;
    setState(() {
      _filePath = requested;
      _error = null;
      _jobId = null;
    });
    _refreshSkippedPages();
    _refreshChapterLabels();
  }

  String _titleOf(String path) => path.split(RegExp(r'[\\/]')).last;

  /// Runs the next waiting conversion once this one is over.
  void _startNextQueued() {
    if (!mounted || _submitting) return;
    final queue = ref.read(conversionQueueProvider);
    final next = queue.next;
    final source = next == null
        ? null
        : queue.entry(next)?['source'] as String?;
    if (next == null || source == null) return;
    setState(() => _filePath = source);
    _submit(entryId: next);
  }

  /// Starts at once when idle; otherwise waits behind the running conversion.
  void _addToQueue() {
    final path = _filePath;
    if (path == null) return;
    if (!_submitting) {
      _submit();
      return;
    }
    ref
        .read(conversionQueueProvider.notifier)
        .add(
          'manual-${DateTime.now().microsecondsSinceEpoch}',
          _titleOf(path),
          path,
        );
  }

  /// The Rust core appends its progress to `conversion.log` in the job directory (nested under
  /// the requested root on Android); the active voice is read from it while the job runs.
  void _pollRunningLog() {
    final root = _activeNativeOutputPath;
    if (root == null) return;
    try {
      final text = readRunningConversionLog(root);
      if (text == null) return;
      if (mounted && text != _runningLog) setState(() => _runningLog = text);
    } on FileSystemException {
      // The job directory may not exist yet or may be mid-write.
    }
  }

  @override
  void dispose() {
    _voicePoll?.cancel();
    // Leaving this screen is not the user's consent to cancel: the conversion keeps running (Android keeps it
    // alive with a foreground service) and its result is recorded when it finishes. Only the Cancel button cancels.
    _chapterPlayer?.dispose();
    _voiceSession.end();
    _voiceSubscription?.cancel();
    _rangeController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ConvertScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFilePath != oldWidget.initialFilePath &&
        widget.initialFilePath != null) {
      _filePath = widget.initialFilePath;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshChapterLabels();
      });
    }
  }

  Future<void> _pickFile() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        const channel = MethodChannel('epub_to_mp3/incoming_documents');
        final path = await channel.invokeMethod<String>('pickDocument');
        if (!mounted || path == null || path.isEmpty) return;
        _applyPickedFile(path);
      } on PlatformException catch (error) {
        if (mounted) setState(() => _error = error.message ?? error.code);
      }
      return;
    }
    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'pdf'],
    );
    if (result == null) return;
    final path = result.path;
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      setState(
        () => _error = 'The selected file is not accessible on this device.',
      );
      return;
    }
    _applyPickedFile(path);
  }

  /// One result of either picker: the new file replaces the old one and everything derived from it.
  void _applyPickedFile(String path) {
    setState(() {
      _filePath = path;
      _error = null;
      _jobId = null;
    });
    _refreshSkippedPages();
    _refreshChapterLabels();
  }

  Future<void> _stopActiveConversion() async {
    final output = _activeNativeOutputPath;
    final active = _activeConverter;
    if (output != null && active != null) {
      await active.cancelConversion(outputPath: output);
    } else {
      await widget.cancelConversion?.call();
    }
  }

  Future<void> _cancel() async {
    if (!_submitting || _cancelling) return;
    setState(() => _cancelling = true);
    await _stopActiveConversion();
  }

  Future<void> _pauseQueueEntry(String id) async {
    final active = _submitting && _activeQueueEntryId == id;
    ref.read(conversionQueueProvider.notifier).pause(id);
    if (active && !_pausing) {
      setState(() => _pausing = true);
      await _stopActiveConversion();
    }
  }

  void _resumeQueueEntry(String id) {
    ref.read(conversionQueueProvider.notifier).resume(id);
    _startNextQueued();
  }

  void _moveQueueEntry(String id, int to) =>
      ref.read(conversionQueueProvider.notifier).move(id, to);

  void _removeQueueEntry(String id) =>
      ref.read(conversionQueueProvider.notifier).remove(id);

  Future<String?> _libraryIdOfContent(String path) async {
    try {
      if (!File(path).existsSync()) return null;
      final id = await LibraryStore.contentHash(path);
      final books = ref.read(libraryStoreProvider).books;
      return books.any((book) => book.id == id) ? id : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _submit({String? entryId}) async {
    final path = _filePath;
    if (path == null || path.isEmpty || _submitting) return;
    final range = parseChapterRange(
      _rangeController.text,
      chapterLabels: _chapterLabels,
    );
    final start = range.start;
    final end = range.end;
    final rangeError = range.error;
    if (rangeError != null) {
      setState(() {
        _error = rangeError;
        _jobId = null;
      });
      return;
    }
    final engine = _engine;
    final voice = _voice;
    final allowSecondary = _allowSecondary;
    final language = _language.isEmpty ? null : _language;
    final includeCover = _includeCover;
    final normalizeAudio = _normalizeAudio;
    final clearCache = _clearCache;
    final forceReprocess = _forceReprocess;
    final startedAt = DateTime.now().toUtc();
    final jobStore = ref.read(localConversionJobStoreProvider);
    final matchingBooks = ref
        .read(libraryStoreProvider)
        .books
        .where((book) => book.filePath == path);
    // The Convert tab may pick another copy of a book the library holds: the same bytes are
    // the same book (the library's id is the content hash), so its audio is filed there.
    final bookId = matchingBooks.isNotEmpty
        ? matchingBooks.first.id
        : await _libraryIdOfContent(path) ?? path;
    final queue = ref.read(conversionQueueProvider.notifier);
    final queued = entryId ?? 'manual-${DateTime.now().microsecondsSinceEpoch}';
    if (entryId == null) queue.add(queued, _titleOf(path), path);
    queue.start(queued);
    final attempt = ref.read(conversionQueueProvider).attemptOf(queued);
    final runToken = ++_runToken;
    _activeQueueEntryId = queued;
    var cancelledByUser = false;
    setState(() {
      _submitting = true;
      _cancelling = false;
      _pausing = false;
      _error = null;
      _historyError = null;
      _jobId = null;
      _usedSelections = const [];
    });
    try {
      final settings = ref.read(settingsProvider);
      final saved = settings.ttsPreferences;
      final selected = manualConversionPreferences(
        engine: engine,
        voice: voice,
        allowSecondary: allowSecondary,
        saved: saved,
        silenceTrim: _silenceTrim,
      );
      final request = ConversionRequest(
        filePath: path,
        ttsPreferences: selected,
        engine: selected.primary.engine,
        voice: selected.primary.voice ?? selected.primary.modelId ?? '',
        language: language,
        chapterStart: start,
        chapterEnd: end ?? start,
        includeCover: includeCover,
        normalizeAudio: normalizeAudio,
        clearCache: clearCache,
        forceReprocess: forceReprocess,
      );
      final starter =
          widget.startConversion ??
          (request) async {
            if (_usesEmbeddedConversion) {
              final root = await getApplicationDocumentsDirectory();
              final output =
                  '${root.path}/audiobooks/${DateTime.now().millisecondsSinceEpoch}';
              _activeNativeOutputPath = output;
              final converter = ref.read(embeddedConverterProvider);
              if (matchingBooks.isNotEmpty) {
                await switchChapterLayout(
                  bookId: bookId,
                  inputPath: request.filePath,
                  converter: converter,
                  prefs: ref.read(sharedPrefsProvider),
                  bookmarks: ref.read(bookmarkStoreProvider),
                );
              }
              if (converter is CancellableEmbeddedConverter) {
                _activeConverter = converter as CancellableEmbeddedConverter;
                _activeConverterIsAndroid =
                    converter is AndroidEmbeddedConverter;
              }
              final support = await getApplicationSupportDirectory();
              return converter.convert(
                optionsJson: request.ttsPreferences.optionsJson(
                  modelsRoot: '${support.path}/tts-models',
                  language: request.language,
                  clearCache: request.clearCache,
                  forceReprocess: request.forceReprocess,
                ),
                inputPath: request.filePath,
                outputPath: output,
                chapterStart: request.chapterStart,
                chapterEnd: request.chapterEnd,
              );
            }
            throw EmbeddedConverterUnavailable(
              'No local Rust conversion adapter is registered for this platform.',
            );
          };
      debugPrint(
        narrationVoiceLogLine(
          language: request.language ?? '-',
          status: LanguageModelStatus.selected,
          source: 'manual',
          engine: request.engine,
          voice: request.voice,
        ),
      );
      _voiceSession.begin(request.filePath);
      _runningLog = null;
      _voicePoll?.cancel();
      _voicePoll = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _pollRunningLog(),
      );
      final result = await starter(request);
      var jobId = result;
      var actual = <TtsSelection>[];
      var nativeFallbackUsed = false;
      String? historyError;
      try {
        var raw = result;
        final manifestFile = File(raw);
        if (raw.endsWith('.json') && manifestFile.isAbsolute) {
          raw = await manifestFile.readAsString();
        }
        Map<String, dynamic>? completedManifest;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            completedManifest = Map<String, dynamic>.from(
              decoded['manifest'] is Map ? decoded['manifest'] as Map : decoded,
            );
          }
        } on FormatException {
          // An injected legacy ID does not establish a manifest or history.
          if (raw.trimLeft().startsWith('{') || raw != result) rethrow;
        }
        if (completedManifest != null) {
          if (completedManifest['jobId'] is String) {
            jobId = completedManifest['jobId'] as String;
          }
          nativeFallbackUsed = completedManifest['fallbackUsed'] == true;
          actual = (completedManifest['usedSelections'] as List? ?? const [])
              .whereType<Map>()
              .map(
                (value) =>
                    TtsSelection.fromJson(Map<String, dynamic>.from(value)),
              )
              .toList();
          await jobStore.saveCompletedManifest(
            manifest: completedManifest,
            bookId: bookId,
            startedAt: startedAt,
            outputDirectory: manualConversionOutputDirectory(
              requestOutputDirectory: _activeNativeOutputPath,
              jobId: jobId,
              android: _activeConverterIsAndroid,
            ),
            conversionOptionsJson: request.ttsPreferences.optionsJson(
              language: request.language,
              clearCache: request.clearCache,
              forceReprocess: request.forceReprocess,
            ),
          );
          if (mounted) {
            ref.invalidate(localConversionHistoryProvider);
          }
        }
      } catch (error) {
        // The native operation already completed; a history failure is not
        // a conversion failure and must not invite another synthesis attempt.
        historyError = error.toString();
      }
      queue.complete(queued, jobId, attempt: attempt);
      if (!mounted || _runToken != runToken) return;
      final paused =
          _pausing ||
          ref.read(conversionQueueProvider).entry(queued)?['state'] == 'paused';
      if (paused) {
        setState(() {
          _submitting = false;
          _pausing = false;
        });
        return;
      }
      if (nativeFallbackUsed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.ttsSecondaryUsedNotice),
          ),
        );
      }
      setState(() {
        _completedBookId = bookId;
        _completedPath = path;
        _jobId = jobId;
        _usedSelections = actual;
        _historyError = historyError;
        _submitting = false;
      });
    } catch (e) {
      final paused =
          _pausing ||
          ref.read(conversionQueueProvider).entry(queued)?['state'] == 'paused';
      cancelledByUser = _cancelling && !paused;
      if (cancelledByUser) {
        queue.cancel(queued, attempt: attempt);
      } else if (!paused) {
        queue.fail(queued, e.toString(), attempt: attempt);
      }
      if (!mounted || _runToken != runToken) return;
      final l10n = AppLocalizations.of(context)!;
      setState(() {
        _error = (cancelledByUser || paused)
            ? null
            : localizedConversionFailure(l10n, e);
        _submitting = false;
        _cancelling = false;
        _pausing = false;
      });
    } finally {
      if (_runToken == runToken) {
        _voicePoll?.cancel();
        _voiceSession.end();
        _activeNativeOutputPath = null;
        _activeQueueEntryId = null;
      }
      if (mounted && !cancelledByUser) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _startNextQueued());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobId = _jobId;
    final t = AppLocalizations.of(context)!;
    ref.listen<String?>(
      manualDownloadRequestProvider,
      (_, requested) => _takeRequestedBook(requested),
    );
    final queue = ref.watch(conversionQueueProvider);
    return Scaffold(
      appBar: AppBar(title: Text(t.convertTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          OutlinedButton.icon(
            onPressed: _pickFile,
            icon: const Icon(Icons.attach_file),
            label: Text(
              _filePath == null
                  ? t.convertChooseFile
                  : _filePath!.split(RegExp(r'[\\/]')).last,
            ),
          ),
          ValueListenableBuilder<({int page, int total})?>(
            valueListenable: pdfOcrProgress,
            builder: (context, progress, _) => progress == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      t.ocrRecognizingPage(progress.page, progress.total),
                      key: const ValueKey('ocr-progress'),
                    ),
                  ),
          ),
          if (_skippedPages > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(t.pdfPagesSkipped(_skippedPages)),
            ),
          if (_submitting) ActiveVoiceLine(log: _runningLog),
          if (_usedSelections.isNotEmpty)
            Text(
              t.ttsActualVoices(
                _usedSelections
                    .map((selection) => selection.displayName)
                    .join(', '),
              ),
            ),
          const SizedBox(height: 16),
          ConversionOptionsSection(
            engine: _engine,
            allowSecondary: _allowSecondary,
            voice: _voice,
            language: _language,
            rangeController: _rangeController,
            chapterLabels: _chapterLabels,
            includeCover: _includeCover,
            normalizeAudio: _normalizeAudio,
            silenceTrim:
                _silenceTrim ??
                ref.watch(settingsProvider).ttsPreferences.silenceTrim,
            onSilenceTrimChanged: (value) =>
                setState(() => _silenceTrim = value),
            usesEmbeddedConversion: _usesEmbeddedConversion,
            onEngineChanged: (value) => setState(() => _engine = value),
            onAllowSecondaryChanged: (value) =>
                setState(() => _allowSecondary = value),
            onVoiceChanged: (value) => setState(() => _voice = value),
            onLanguageChanged: (value) => setState(() => _language = value),
            onIncludeCoverChanged: (value) =>
                setState(() => _includeCover = value),
            onNormalizeAudioChanged: (value) =>
                setState(() => _normalizeAudio = value),
            clearCache: _clearCache,
            forceReprocess: _forceReprocess,
            onClearCacheChanged: (value) => setState(() => _clearCache = value),
            onForceReprocessChanged: (value) =>
                setState(() => _forceReprocess = value),
          ),
          ManualConversionProgress(
            submitting: _submitting,
            jobId: jobId,
            historyError: _historyError,
            error: _error,
            onRetry: _submit,
            log: _runningLog,
            readyChapters: _readyChapters,
            onPlayChapter: _playChapter,
          ),
          if (jobId != null &&
              !_submitting &&
              _error == null &&
              _completedBookId != null &&
              _completedPath != null)
            ManualConversionActions(
              key: ValueKey('manual-actions-$jobId'),
              filePath: _completedPath!,
              bookId: _completedBookId!,
              jobId: jobId,
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _filePath == null || _submitting ? null : _submit,
            icon: const Icon(Icons.play_arrow),
            label: Text(t.convertStart),
          ),
          OutlinedButton.icon(
            key: const ValueKey('convert-add-to-queue'),
            onPressed: _filePath == null ? null : _addToQueue,
            icon: const Icon(Icons.playlist_add),
            label: Text(t.convertAddToQueue),
          ),
          if (_submitting)
            OutlinedButton(
              onPressed: _cancelling ? null : _cancel,
              child: Text(t.cancel),
            ),
          ConvertQueueSection(
            queue: queue,
            onMove: _moveQueueEntry,
            onPause: _pauseQueueEntry,
            onResume: _resumeQueueEntry,
            onRemove: _removeQueueEntry,
          ),
        ],
      ),
    );
  }
}
