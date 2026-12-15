import '../reader/epub_reader_resources.dart';
import '../library/storage/local_fulltext_cache.dart';

import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../../models/ebook_fulltext.dart';
import '../../models/language_model_resolution.dart';
import '../../models/narration_plan.dart';
import 'embedded_conversion_contract.dart';
import 'model_install/android_model_install_operations.dart';
import 'model_install/model_install_models.dart';
import 'model_install/model_install_runner.dart';
import 'embedded_conversion_result.dart';
import 'pdf_ocr_preparer.dart';
import 'converter_core_json.dart' show converterLibraryPath;
import 'desktop_language_model_bindings.dart';
import 'first_launch_voices.dart';
import '../playback/desktop_listening_schedule.dart';
import '../playback/listening_schedule.dart';
import '../playback/growing_chapter_audio_source.dart';
import '../playback/android_speech_fallback.dart';

part 'android_conversion_model_channels.dart';

final _androidChunkEvents = const EventChannel('epub_to_mp3/audio_chunks')
    .receiveBroadcastStream();

/// The Android implementation invokes the registered native converter through
/// the platform channel. It never falls back to HTTP.
class AndroidEmbeddedConverter
    with _AndroidConversionModelChannels
    implements
        EmbeddedConverter,
        StreamingChapterConverter,
        PositionedChapterConverter,
        CancellableEmbeddedConverter,
        ListeningScheduleFactory,
        FirstLaunchVoicesCapable,
        FoldedLayoutParser {
  AndroidEmbeddedConverter({
    MethodChannel? channel,
    Stream<dynamic>? chunkEvents,
    this._scheduleOpener,
    this._firstLaunchPlan,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _chunkEvents = chunkEvents ?? _androidChunkEvents;

  final ListeningSchedule Function(int initialChapterIndex)? _scheduleOpener;

  /// Reads converter-core's `first_launch_plan`; null opens the app's native library (SHARED-F10).
  final String Function(String requestJson)? _firstLaunchPlan;
  late final DesktopLanguageModelBindings _bindings = DesktopLanguageModelBindings(
    library: ffi.DynamicLibrary.open(converterLibraryPath()),
  );

  @override
  bool get supportsFirstLaunchVoices =>
      _firstLaunchPlan != null || _bindings.hasFirstLaunchModels;

  @override
  Future<List<FirstLaunchVoice>> firstLaunchVoices({
    required List<String> deviceLanguages,
    required List<String> installedModelIds,
    required String platform,
    int? androidApi,
  }) async => FirstLaunchVoice.parseAll(
    (_firstLaunchPlan ?? _bindings.firstLaunchModelsJson)(
      jsonEncode({
        'schema_version': 1,
        'device_languages': deviceLanguages,
        'installed_model_ids': installedModelIds,
        'platform': platform,
        'android_api': ?androidApi,
      }),
    ),
  );

  /// The same converter-core scheduler Linux and Windows use (SHARED-F2): window, seek,
  /// feedback and generation come from Rust, not from a fixed Dart window.
  @override
  ListeningSchedule createListeningSchedule(int initialChapterIndex) =>
      (_scheduleOpener ??
      (chapter) => DesktopListeningSchedule(
        ffi.DynamicLibrary.open(converterLibraryPath()),
        chapter,
      ))(initialChapterIndex);

  static const channelName = 'epub_to_mp3/embedded_converter';
  @override
  final MethodChannel _channel;
  final Stream<dynamic> _chunkEvents;
  final Map<String, GrowingChapterAudioSource> _liveStreams = {};
  final Set<String> _cancelledStreams = {};
  final AndroidSpeechFallback _speechFallback = AndroidSpeechFallback();
  late final _pdfOcr = PdfOcrPreparer.android(_channel);
  final _pdfWordBoxRepairs = <String, Future<int>>{};

  /// Backfills coordinates for stored OCR without parsing the book again.
  Future<int> repairPdfWordBoxes(String path) => _pdfWordBoxRepairs.putIfAbsent(
    path,
    () => _pdfOcr.reboxMissing(path).whenComplete(() {
      _pdfWordBoxRepairs.remove(path);
    }),
  );

  @override
  Future<void> cancelConversion({String? inputPath, String? outputPath}) async {
    try {
      final arguments = <String, String>{};
      if (inputPath != null) arguments['inputPath'] = inputPath;
      if (outputPath != null) arguments['outputPath'] = outputPath;
      await _channel.invokeMethod<void>('cancelConversion', arguments);
    } on MissingPluginException {
      // Older platform builds have no cancellation entry point.
    } on PlatformException {
      // The activity may already have exited.
    }
  }

  @override
  Future<void> cancelStreamingChapter(String outputPath) async {
    final source = _liveStreams[outputPath];
    if (source != null) {
      _cancelledStreams.add(outputPath);
      source.fail(StateError('Chapter stream cancelled'));
    }
    await cancelConversion(outputPath: outputPath);
  }

  @override
  Future<ConvertedChapterAudio> streamChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) => _streamFrom(
    inputPath: inputPath,
    outputPath: outputPath,
    chapterIndex: chapterIndex,
    optionsJson: optionsJson,
    onFirstAudio: onFirstAudio,
  );

  /// Rust starts synthesis at [textOffset] (Unicode scalars) inside the chapter.
  @override
  Future<ConvertedChapterAudio> convertPositionedChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    required int textOffset,
    String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio,
  }) => _streamFrom(
    inputPath: inputPath,
    outputPath: outputPath,
    chapterIndex: chapterIndex,
    optionsJson: optionsJson,
    textOffset: textOffset,
    onFirstAudio: onFirstAudio ?? (_) async {},
  );

  Future<ConvertedChapterAudio> _streamFrom({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    int? textOffset,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) async {
    if (_liveStreams.containsKey(outputPath)) {
      // Same rule as the desktop transport: the first stream keeps the output directory.
      throw EmbeddedConversionFailure(
        'CONVERSION_BUSY',
        'An active stream already owns this output directory',
      );
    }
    final source = GrowingChapterAudioSource(outputPath);
    _liveStreams[outputPath] = source;
    void checkActive() {
      if (_cancelledStreams.contains(outputPath)) {
        throw StateError('Chapter stream cancelled');
      }
    }

    Future<void> events = Future.value();
    Object? eventError;
    var accepting = true;
    final delivery = FirstAudioDelivery();
    final subscription = _chunkEvents.listen(
      (event) {
        if (!accepting ||
            event is! Map ||
            event['requestId'] != outputPath ||
            event['chapterIndex'] != chapterIndex) {
          return;
        }
        events = events
            .then((_) async {
              if (!accepting || eventError != null || source.isComplete) return;
              await source.append(
                event['chunkIndex'] as int,
                event['path'] as String,
              );
              if (!delivery.started && source.chunkCount > 0) {
                delivery.start(() => onFirstAudio(source), (error) {
                  source.fail(error);
                  return cancelConversion(outputPath: outputPath);
                });
              }
            })
            .catchError((Object error) {
              eventError = error;
              source.fail(error);
            });
      },
      onError: (Object error) {
        eventError = error;
        source.fail(error);
      },
    );
    try {
      await ensureRuntimeLoaded();
      checkActive();
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (await _channel.invokeMethod<bool>('streamReady') != true) {
        checkActive();
        if (DateTime.now().isAfter(deadline)) {
          throw EmbeddedConversionFailure(
            'STREAM_UNAVAILABLE',
            'Android streaming listener is unavailable',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      checkActive();
      final raw = await _channel.invokeMethod<String>('convert', {
        'perFile': true,
        'inputPath': inputPath,
        'outputPath': outputPath,
        'optionsJson': ?optionsJson,
        'chapterStart': chapterIndex,
        'chapterEnd': chapterIndex,
        'streaming': true,
        'textOffset': ?textOffset,
      });
      await events;
      checkActive();
      if (eventError != null) throw eventError!;
      if (raw == null || !delivery.started) {
        throw EmbeddedConversionFailure(
          'EMPTY_CHAPTER_STREAM',
          'Rust returned no streaming chapter audio',
        );
      }
      final result = ConvertedChapterAudio.fromNativeResult(
        raw,
        expectedChapterIndex: chapterIndex,
      );
      source.complete(completedPath: result.path);
      await delivery.join();
      checkActive();
      return result;
    } catch (error) {
      source.fail(error);
      await cancelStreamingChapter(outputPath);
      // A failed consumer cancels the conversion: report its error, not that.
      delivery.throwIfFailed();
      rethrow;
    } finally {
      accepting = false;
      await subscription.cancel();
      _liveStreams.remove(outputPath);
      _cancelledStreams.remove(outputPath);
    }
  }

  @override
  Future<void> speakFallback(String text, {required String locale}) =>
      _speechFallback.speak(text, locale: locale);

  @override
  Future<String> synthesizeFallback(
    String text, {
    required String locale,
    required String path,
  }) async {
    try {
      final result = await const MethodChannel('epub_to_mp3/android_tts')
          .invokeMethod<String>('synthesizeToFile', {
            'text': text,
            'locale': locale,
            'path': path,
          })
          .timeout(const Duration(seconds: 90));
      if (result != null && result.isNotEmpty) return result;
    } on PlatformException catch (error) {
      throw EmbeddedConversionFailure(
        'TTS_SYNTHESIS_FAILED',
        error.message ?? error.code,
      );
    } on MissingPluginException catch (error) {
      throw EmbeddedConversionFailure('TTS_UNAVAILABLE', error.toString());
    }
    throw EmbeddedConversionFailure(
      'TTS_SYNTHESIS_EMPTY',
      'Android TTS returned no audio path',
    );
  }

  Future<Map<String, bool>> runtimeStatus() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      if (raw == null) return const {};
      return raw.map((key, value) => MapEntry(key.toString(), value == true));
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  Future<bool> isRuntimeLoaded() async =>
      (await runtimeStatus())['runtimeLoaded'] == true;

  Future<void> ensureRuntimeLoaded() async {
    final status = await runtimeStatus();
    if (status['engineReady'] != true) {
      throw EmbeddedConverterUnavailable(
        'Embedded TTS runtime is not ready: $status',
      );
    }
  }

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) => _parse(inputPath, jobId, perFile: true);

  @override
  Future<EbookFulltext> parseFolded({required String inputPath}) =>
      _parse(inputPath, '', perFile: false);

  Future<EbookFulltext> _parse(
    String inputPath,
    String jobId, {
    required bool perFile,
  }) async {
    try {
      await ensureRuntimeLoaded();
      try {
        await _pdfOcr.prepare(
          inputPath,
          onProgress: (page, total) =>
              pdfOcrProgress.value = (page: page, total: total),
        );
        unawaited(repairPdfWordBoxes(inputPath));
      } finally {
        pdfOcrProgress.value = null;
      }
      final raw = await _channel.invokeMethod<String>('parse', {
        'inputPath': inputPath,
        'jobId': jobId,
        'perFile': perFile,
      });
      if (raw == null || raw.isEmpty) {
        throw PlatformException(
          code: 'EMBEDDED_CONVERTER_UNAVAILABLE',
          message: 'converter-ffi returned no parsed book',
        );
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException(
          'Embedded converter returned invalid metadata',
        );
      }
      if (jobId.isNotEmpty || decoded['jobId'] == null) decoded['jobId'] = jobId;
      final cacheDir = jobId.isEmpty
          ? null
          : await LocalFulltextCache.defaultDirectoryOrNull();
      return EbookFulltext.fromJson(
        await EpubReaderResources.enrich(
          decoded,
          inputPath,
          cacheDirectory: cacheDir,
          bookId: jobId,
        ),
      );
    } on MissingPluginException {
      throw EmbeddedConverterUnavailable();
    } on PlatformException catch (error) {
      throw EmbeddedConversionFailure(
        error.code,
        error.message ?? 'embedded parse failed',
      );
    }
  }

  @override
  Future<String> convert({
    required String inputPath,
    required String outputPath,
    int? chapterStart,
    int? chapterEnd,
    String? optionsJson,
  }) async {
    try {
      debugPrint('AndroidEmbeddedConverter: invoking native convert');
      await ensureRuntimeLoaded();
      // The native channel returns a manifest path or inline JSON. Keep the
      // request observable on Android while the Rust worker runs.
      debugPrint(
        'AndroidEmbeddedConverter: invoking native convert input=$inputPath output=$outputPath',
      );
      final result = await _channel.invokeMethod<String>('convert', {
        'perFile': true,
        'inputPath': inputPath,
        'outputPath': outputPath,
        'optionsJson': ?optionsJson,
        'chapterStart': chapterStart ?? -1,
        'chapterEnd': chapterEnd ?? -1,
      });
      if (result == null || result.isEmpty) {
        throw PlatformException(
          code: 'EMBEDDED_CONVERTER_UNAVAILABLE',
          message: 'converter-ffi returned no result',
        );
      }
      final decoded = jsonDecode(result);
      if (decoded is Map<String, dynamic> && decoded['manifest'] is Map) {
        final manifest = Map<String, dynamic>.from(decoded['manifest'] as Map);
        final chapters = manifest['chapters'];
        if (chapters is! List || chapters.isEmpty) {
          throw EmbeddedConversionFailure(
            'EMPTY_MANIFEST',
            'Rust converter returned no chapters',
          );
        }
        return jsonEncode(manifest);
      }
      if (decoded is Map<String, dynamic> && decoded['audioPath'] is String) {
        final audioPath = decoded['audioPath'] as String;
        final manifestPath = decoded['manifestPath'];
        if (manifestPath is String && manifestPath.isNotEmpty) {
          return manifestPath;
        }
        return audioPath;
      }
      if (decoded is Map<String, dynamic> && decoded['chapters'] is List) {
        return result;
      }
      return result;
    } on MissingPluginException {
      throw EmbeddedConverterUnavailable();
    } on PlatformException catch (error) {
      throw EmbeddedConversionFailure(
        error.code,
        error.message ?? 'embedded conversion failed',
      );
    }
  }

  @override
  Future<ConvertedChapterAudio> convertChapter({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
  }) async {
    try {
      await ensureRuntimeLoaded();
      final raw = await _channel.invokeMethod<String>('convert', {
        'perFile': true,
        'inputPath': inputPath,
        'outputPath': outputPath,
        'optionsJson': ?optionsJson,
        'chapterStart': chapterIndex,
        'chapterEnd': chapterIndex,
      });
      if (raw == null || raw.isEmpty) {
        throw EmbeddedConversionFailure(
          'EMPTY_CHAPTER_RESULT',
          'Rust converter returned no chapter result',
        );
      }
      return ConvertedChapterAudio.fromNativeResult(
        raw,
        expectedChapterIndex: chapterIndex,
      );
    } on MissingPluginException {
      throw EmbeddedConverterUnavailable();
    } on PlatformException catch (error) {
      throw EmbeddedConversionFailure(
        error.code,
        error.message ?? 'embedded chapter conversion failed',
      );
    }
  }
}
