import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../services/conversion/running_progress_log.dart';
import '../services/storage/chapter_layout_switch.dart';
import '../services/conversion/conversion_failure_message.dart';
import '../services/audio_share.dart' show availableAudioPaths;
import '../services/conversion/audio_export.dart';
import '../services/conversion/local_conversion_record.dart';
import '../services/conversion/manual_conversion_output.dart';
import '../services/playback/platform_voice_notice.dart';
import '../services/conversion/embedded_converter.dart';
import '../services/conversion/desktop_embedded_converter.dart';
import 'library_screen.dart' show libraryStoreProvider;
import 'active_voice_line.dart';
import '../widgets/silence_trim_field.dart';

import '../state/providers.dart';
import '../l10n/app_localizations.dart';
import '../services/conversion/pdf_ocr_preparer.dart';
import '../models/tts_preferences.dart';

part 'conversion_options_section.dart';
part 'manual_conversion_progress.dart';
part 'manual_conversion_actions.dart';

class ConversionRequest {
  const ConversionRequest({
    required this.filePath,
    required this.engine,
    required this.voice,
    required this.language,
    this.ttsPreferences = const TtsPreferences.appDefaults(),
    this.chapterStart,
    this.chapterEnd,
    this.includeCover = true,
    this.normalizeAudio = true,
  });

  final TtsPreferences ttsPreferences;
  final String filePath;
  final String engine;
  final String voice;
  final String? language;
  final int? chapterStart;
  final int? chapterEnd;
  final bool includeCover;
  final bool normalizeAudio;
}

typedef ConversionStarter = Future<String> Function(ConversionRequest request);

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
  final _startController = TextEditingController();
  final _endController = TextEditingController();
  bool _includeCover = true;
  bool _normalizeAudio = true;
  SilenceTrim? _silenceTrim;
  bool _submitting = false;
  String? _jobId;
  bool _cancelling = false;
  String? _completedBookId;
  String? _completedPath;
  String? _error;
  String? _historyError;
  final _voiceSession = PlatformVoiceNoticeSession();
  StreamSubscription<dynamic>? _voiceSubscription;
  AndroidEmbeddedConverter? _activeAndroidConverter;
  DesktopEmbeddedConverter? _activeDesktopConverter;
  String? _activeNativeOutputPath;
  Timer? _voicePoll;
  String? _runningLog;
  int _skippedPages = 0;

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
      if (mounted) _refreshSkippedPages();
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
      final requested = ref.read(manualDownloadRequestProvider);
      if (!mounted || requested == null) return;
      ref.read(manualDownloadRequestProvider.notifier).state = null;
      setState(() {
        _filePath = requested;
        _error = null;
        _jobId = null;
      });
      _refreshSkippedPages();
      _submit();
    });
  }

  /// The Rust core appends its progress to `conversion.log` in the job directory (nested under
  /// the requested root on Android); the active voice is read from it while the job runs.
  void _pollRunningLog() {
    final root = _activeNativeOutputPath;
    if (root == null) return;
    try {
      var file = File('$root/conversion.log');
      if (!file.existsSync()) {
        final nested = Directory(root)
            .listSync()
            .whereType<Directory>()
            .map((d) => File('${d.path}/conversion.log'));
        file = nested.firstWhere((f) => f.existsSync(), orElse: () => file);
      }
      if (!file.existsSync()) return;
      final text = file.readAsStringSync();
      if (mounted && text != _runningLog) setState(() => _runningLog = text);
    } on FileSystemException {
      // The job directory may not exist yet or may be mid-write.
    }
  }

  @override
  void dispose() {
    _voicePoll?.cancel();
    final converter = _activeAndroidConverter;
    final output = _activeNativeOutputPath;
    if (_submitting && output != null && converter != null) {
      unawaited(converter.cancelConversion(outputPath: output));
    }
    if (_submitting && output != null && _activeDesktopConverter != null) {
      unawaited(_activeDesktopConverter!.cancelConversion(outputPath: output));
    }
    _voiceSession.end();
    _voiceSubscription?.cancel();
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ConvertScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFilePath != oldWidget.initialFilePath &&
        widget.initialFilePath != null) {
      _filePath = widget.initialFilePath;
    }
  }

  Future<void> _pickFile() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        const channel = MethodChannel('epub_to_mp3/incoming_documents');
        final path = await channel.invokeMethod<String>('pickDocument');
        if (!mounted || path == null || path.isEmpty) return;
        setState(() {
          _filePath = path;
          _error = null;
          _jobId = null;
        });
        _refreshSkippedPages();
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
    setState(() {
      _filePath = path;
      _error = null;
      _jobId = null;
    });
    _refreshSkippedPages();
  }

  Future<void> _cancel() async {
    if (!_submitting || _cancelling) return;
    setState(() => _cancelling = true);
    final output = _activeNativeOutputPath;
    final android = _activeAndroidConverter;
    final desktop = _activeDesktopConverter;
    if (output != null && android != null) {
      await android.cancelConversion(outputPath: output);
    } else if (output != null && desktop != null) {
      await desktop.cancelConversion(outputPath: output);
    } else {
      await widget.cancelConversion?.call();
    }
  }

  Future<void> _submit() async {
    final path = _filePath;
    if (path == null || path.isEmpty || _submitting) return;
    final startText = _startController.text.trim();
    final endText = _endController.text.trim();
    final start = int.tryParse(startText);
    final end = int.tryParse(endText);
    bool validPosition(String text, int? position) =>
        text.isEmpty ||
        (RegExp(r'^[0-9]+$').hasMatch(text) &&
            position != null &&
            position <= 2147483647);
    String? rangeError;
    if (!validPosition(startText, start) || !validPosition(endText, end)) {
      rangeError =
          'Chapter positions must be non-negative integers up to 2147483647.';
    } else if (start == null && end != null) {
      rangeError = 'Enter From when specifying To.';
    } else if (start != null && end != null && end < start) {
      rangeError = 'To must be greater than or equal to From.';
    }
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
    final startedAt = DateTime.now().toUtc();
    final jobStore = ref.read(localConversionJobStoreProvider);
    final matchingBooks = ref
        .read(libraryStoreProvider)
        .books
        .where((book) => book.filePath == path);
    final bookId = matchingBooks.isEmpty ? path : matchingBooks.first.id;
    setState(() {
      _submitting = true;
      _cancelling = false;
      _error = null;
      _historyError = null;
      _jobId = null;
      _usedSelections = const [];
    });
    try {
      final settings = ref.read(settingsProvider);
      final saved = settings.ttsPreferences;
      final manualPrimary = switch (engine) {
        'piper' => TtsSelection.automaticPiper,
        'system' => TtsSelection.system,
        _ => TtsSelection(engine: 'edge', voice: voice),
      };
      final selected =
          (engine == 'preferences'
                  ? saved
                  : TtsPreferences(
                      primary: manualPrimary,
                      secondary:
                          allowSecondary &&
                              saved.secondary?.representsSameRequest(
                                    manualPrimary,
                                  ) !=
                                  true
                          ? saved.secondary
                          : null,
                      allowOnlineFallback:
                          allowSecondary && saved.allowOnlineFallback,
                      policyVersion: saved.policyVersion,
                      footnoteNarration: saved.footnoteNarration,
                      silenceTrim: saved.silenceTrim,
                    ))
              .withSilenceTrim(_silenceTrim ?? saved.silenceTrim);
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
              if (converter is AndroidEmbeddedConverter) {
                _activeAndroidConverter = converter;
              }
              if (converter is DesktopEmbeddedConverter) {
                _activeDesktopConverter = converter;
              }
              final support = await getApplicationSupportDirectory();
              return converter.convert(
                optionsJson: request.ttsPreferences.optionsJson(
                  modelsRoot: '${support.path}/tts-models',
                  language: request.language,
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
              android: _activeAndroidConverter != null,
            ),
            conversionOptionsJson: request.ttsPreferences.optionsJson(
              language: request.language,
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
      if (!mounted) return;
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
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      setState(() {
        _error = _cancelling ? null : localizedConversionFailure(l10n, e);
        _submitting = false;
        _cancelling = false;
      });
    } finally {
      _voicePoll?.cancel();
      _voiceSession.end();
      _activeNativeOutputPath = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobId = _jobId;
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: t.jobsTitle,
            icon: const Icon(Icons.history),
            onPressed: () => ref.read(appDestinationProvider.notifier).state =
                AppDestination.history,
          ),
        ],
        title: Text(t.convertTitle),
      ),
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
            startController: _startController,
            endController: _endController,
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
          ),
          ManualConversionProgress(
            submitting: _submitting,
            jobId: jobId,
            historyError: _historyError,
            error: _error,
            onRetry: _submit,
            log: _runningLog,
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
          if (_submitting)
            OutlinedButton(
              onPressed: _cancelling ? null : _cancel,
              child: Text(t.cancel),
            ),
        ],
      ),
    );
  }
}
