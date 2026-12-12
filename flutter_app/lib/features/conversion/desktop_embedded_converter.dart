import 'dart:convert';
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io' show Platform;

import 'model_install/desktop_model_install_operations.dart';
import 'model_install/model_install_models.dart';
import 'model_install/model_install_runner.dart';
import '../../models/ebook_fulltext.dart';
import '../../models/language_model_resolution.dart';
import '../../models/narration_plan.dart';
import '../library/storage/local_fulltext_cache.dart';
import 'converter_core_json.dart';
import 'desktop_conversion_runner.dart';
import 'desktop_conversion_worker.dart';
import 'desktop_language_model_bindings.dart';
import 'desktop_pdf_ocr.dart';
import 'desktop_session_reader.dart';
import 'desktop_voice_audition.dart';
import 'embedded_converter.dart';
import 'voice_audition.dart';
import 'pdf_ocr_preparer.dart';
import '../playback/desktop_chapter_streams.dart';
import '../playback/desktop_listening_schedule.dart';
import '../playback/growing_chapter_audio_source.dart';
import '../playback/listening_schedule.dart';
import 'desktop_tts_model_adapter.dart';
import 'first_launch_voices.dart';

export 'desktop_audio_export.dart' show desktopExportMp3Json;
export 'desktop_book_structure.dart' show desktopBookStructure;
export 'desktop_chapter_names.dart' show desktopChapterNamesJson;
export 'desktop_conversion_worker.dart'
    show
        DesktopConversionRequest,
        runDesktopConversionWorker,
        runDesktopManualModelCatalogWorker,
        runDesktopModelInstallWorker,
        runDesktopModelProbeWorker,
        runDesktopParseWorker;
export 'desktop_filename_cover.dart' show desktopFilenameCoverJson;
export 'desktop_library_metadata.dart'
    show desktopLibraryMetadataJson, desktopLibraryShelfJson;
export 'desktop_pdf_ocr.dart'
    show
        desktopPdfImagePagesJson,
        desktopPdfOcrPageSet,
        desktopPdfOcrPageWordsSet;
export 'desktop_voice_audition.dart' show desktopVoiceAuditionRender;
export '../playback/desktop_listening_schedule.dart'
    show DesktopListeningSchedule;

/// Direct Linux/Windows adapter over converter-ffi; no HTTP or Python runtime.
final class DesktopEmbeddedConverter extends UnavailableEmbeddedConverter
    implements
        FirstLaunchVoicesCapable,
        CancellableEmbeddedConverter,
        StreamingChapterConverter,
        ListeningScheduleFactory,
        ManualTtsModelCatalog,
        BackgroundPacingCapable,
        PositionedChapterConverter,
        NarrationPlanCapable,
        FoldedLayoutParser {
  DesktopEmbeddedConverter({ffi.DynamicLibrary? library, String? libraryPath})
    : _libraryPath = libraryPath ?? _resolveLibraryPath(),
      _workerLibraryAvailable = library == null || libraryPath != null,
      _library =
          library ??
          ffi.DynamicLibrary.open(libraryPath ?? _resolveLibraryPath()) {
    _sessions = DesktopSessionReader(_library);
  }

  late final DesktopTtsModelAdapter _models = DesktopTtsModelAdapter(
    library: _library,
  );
  final ffi.DynamicLibrary _library;
  late final DesktopSessionReader _sessions;
  final String _libraryPath;

  /// Renders voice samples through this converter's native library.
  AuditionRender get voiceAuditionRender =>
      desktopVoiceAuditionRender(libraryPath: _libraryPath);

  /// Scanned PDF pages are read by Tesseract (Linux) or Windows.Media.Ocr (Windows), only
  /// when the engine is already installed.
  late final PdfOcrPreparer? _pdfOcr = Platform.isLinux || Platform.isWindows
      ? desktopPdfOcrPreparer(_libraryPath)
      : null;
  final _pdfWordBoxRepairs = <String, Future<int>>{};

  /// Restores the word boxes of pages read before they were stored.
  Future<int> repairPdfWordBoxes(String path) =>
      _pdfWordBoxRepairs.putIfAbsent(path, () async {
        try {
          final ocr = _pdfOcr;
          if (ocr == null ||
              !await (ocr.available?.call() ?? Future.value(true))) {
            return 0;
          }
          return await ocr.reboxMissing(path);
        } finally {
          unawaited(_pdfWordBoxRepairs.remove(path));
        }
      });

  final bool _workerLibraryAvailable;
  late final DesktopConversionRunner _runner = DesktopConversionRunner(
    _library,
    _libraryPath,
    _workerLibraryAvailable,
    _sessions,
  );
  late final DesktopChapterStreams _chapterStreams = DesktopChapterStreams(
    _runner,
  );

  static String _resolveLibraryPath() => converterLibraryPath();

  @override
  ListeningSchedule createListeningSchedule(int initialChapterIndex) =>
      DesktopListeningSchedule(_library, initialChapterIndex);

  @override
  Future<String> ttsModels() async => _models.modelsJson();

  /// The limit is process-wide in Rust, so the UI isolate may set it while a
  /// conversion isolate is synthesizing. A library without the symbol (older
  /// build) simply has no pacing.
  @override
  Future<void> setBackgroundCpuLimit(int percent) async {
    try {
      _library
          .lookupFunction<ffi.Void Function(ffi.Uint32), void Function(int)>(
            'converter_set_background_cpu_limit_v1',
          )(percent < 0 ? 0 : percent);
    } on ArgumentError {
      // Symbol missing in this library build.
    }
  }

  late final DesktopLanguageModelBindings _languageModels =
      DesktopLanguageModelBindings(library: _library);

  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async =>
      TtsCatalogLanguage.parseAll(
        _languageModels.catalogLanguagesJson(
          platform: Platform.isWindows ? 'windows' : 'linux',
        ),
      );

  @override
  Future<LanguageModelResolution> resolveLanguageModel(
    LanguageModelRequest request,
  ) async => LanguageModelResolution.parse(
    _languageModels.resolveJson(jsonEncode(request.toJson())),
  );

  @override
  bool get supportsFirstLaunchVoices => _languageModels.hasFirstLaunchModels;

  @override
  Future<List<FirstLaunchVoice>> firstLaunchVoices({
    required List<String> deviceLanguages,
    required List<String> installedModelIds,
    required String platform,
    int? androidApi,
  }) async => FirstLaunchVoice.parseAll(
    _languageModels.firstLaunchModelsJson(
      jsonEncode({
        'schema_version': 1,
        'device_languages': deviceLanguages,
        'installed_model_ids': installedModelIds,
        'platform': platform,
        if (androidApi != null) 'android_api': androidApi,
      }),
    ),
  );

  @override
  bool get supportsNarrationPlan => _languageModels.hasNarrationPlan;

  @override
  Future<NarrationPlan> bookNarrationPlan(NarrationPlanRequest request) async =>
      NarrationPlan.parse(
        _languageModels.narrationPlanJson(jsonEncode(request.toJson())),
      );

  @override
  Future<BookLanguageAnalysis> bookLanguage(String path) async {
    _runner.requireWorkerLibrary();
    return BookLanguageAnalysis.parse(
      await bookLanguageJsonInIsolate(_libraryPath, path),
    );
  }

  @override
  Future<String> ttsManualModels({required String root}) async {
    _runner.requireWorkerLibrary();
    final libraryPath = _libraryPath;
    return _runner.enqueueWorker(
      () => runDesktopManualModelCatalogWorker(libraryPath, root),
    );
  }

  @override
  Future<String> probeTtsModel({
    required String modelId,
    required String root,
    String? language,
  }) async {
    _runner.requireWorkerLibrary();
    final libraryPath = _libraryPath;
    return _runner.enqueueWorker(
      () => runDesktopModelProbeWorker(libraryPath, modelId, root, language),
    );
  }

  @override
  Future<String> installTtsModelFromCatalog({
    required String modelId,
    required String root,
  }) async {
    _runner.requireWorkerLibrary();
    final libraryPath = _libraryPath;
    return _runner.enqueueWorker(
      () => runDesktopModelInstallWorker(libraryPath, modelId, root),
    );
  }

  @override
  Stream<ModelInstallEvent> installTtsModelWithProgress({
    required String modelId,
    required String root,
    ModelInstallCancellation? cancellation,
  }) => ModelInstallRunner(
    operations: DesktopModelInstallOperations(library: _library),
  ).install(modelId: modelId, root: root, cancellation: cancellation);

  @override
  Future<bool> removeTtsModel({
    required String modelId,
    required String root,
  }) async => _models.remove(modelId: modelId, root: root);
  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => _models.metadata(modelId: modelId, root: root);

  /// Cancellation shares only a native control address, never an isolate-owned session.
  @override
  Future<void> cancelConversion({String? inputPath, String? outputPath}) async {
    if (outputPath == null) return;
    await _runner.cancel(outputPath);
  }

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async {
    _runner.requireWorkerLibrary();
    final libraryPath = _libraryPath;
    try {
      await _pdfOcr?.prepare(
        inputPath,
        onProgress: (page, total) =>
            pdfOcrProgress.value = (page: page, total: total),
      );
    } finally {
      pdfOcrProgress.value = null;
    }
    final cacheDir = jobId.isEmpty
        ? null
        : await LocalFulltextCache.defaultDirectoryOrNull();
    return _runner.enqueueWorker(
      () => runDesktopParseWorker(
        libraryPath,
        inputPath,
        jobId,
        cacheDirectoryPath: cacheDir?.path,
      ),
    );
  }

  @override
  Future<EbookFulltext> parseFolded({required String inputPath}) {
    _runner.requireWorkerLibrary();
    final libraryPath = _libraryPath;
    return _runner.enqueueWorker(
      () => runDesktopParseWorker(libraryPath, inputPath, '', folded: true),
    );
  }

  @override
  Future<String> convert({
    required String inputPath,
    required String outputPath,
    int? chapterStart,
    int? chapterEnd,
    String? optionsJson,
  }) async {
    final raw = await _runner.run(
      inputPath,
      outputPath,
      chapterStart ?? -1,
      chapterEnd ?? -1,
      optionsJson,
    );
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic> && decoded['manifest'] is Map) {
      return jsonEncode(decoded['manifest']);
    }
    return raw;
  }

  @override
  Future<ConvertedChapterAudio> convertPositionedChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    required int textOffset,
    String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio,
  }) => _chapterStreams.positioned(
    inputPath: inputPath,
    outputPath: outputPath,
    chapterIndex: chapterIndex,
    textOffset: textOffset,
    optionsJson: optionsJson,
    onFirstAudio: onFirstAudio,
  );

  @override
  Future<ConvertedChapterAudio> streamChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) => _chapterStreams.stream(
    inputPath: inputPath,
    outputPath: outputPath,
    chapterIndex: chapterIndex,
    optionsJson: optionsJson,
    onFirstAudio: onFirstAudio,
  );

  @override
  Future<void> cancelStreamingChapter(String outputPath) =>
      _chapterStreams.cancel(outputPath);

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) async {
    final raw = await _runner.run(
      inputPath,
      outputPath,
      chapterIndex,
      chapterIndex,
      optionsJson,
    );
    return ConvertedChapterAudio.fromNativeResult(
      raw,
      expectedChapterIndex: chapterIndex,
    );
  }
}
