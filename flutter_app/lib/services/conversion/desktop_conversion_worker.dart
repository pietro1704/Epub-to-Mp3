import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' show Directory, File, Platform;
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../../models/ebook_fulltext.dart';
import '../../features/playback/desktop_platform_speech.dart';
import 'desktop_ffi_bindings.dart';
import 'desktop_session_reader.dart';
import 'desktop_tts_model_adapter.dart';
import 'embedded_converter.dart';

/// Only strings and integers cross the worker boundary.
class DesktopConversionRequest {
  const DesktopConversionRequest({
    required this.libraryPath,
    required this.inputPath,
    required this.outputPath,
    required this.chapterStart,
    required this.chapterEnd,
    required this.optionsJson,
    required this.controlAddress,
  });
  final String libraryPath, inputPath, outputPath, optionsJson;
  final int chapterStart, chapterEnd, controlAddress;
}

Future<String> runDesktopConversionWorker(DesktopConversionRequest request) =>
    Isolate.run(() => _convertOnWorker(request));

String _convertOnWorker(DesktopConversionRequest request) {
  final options = Map<String, dynamic>.from(
    jsonDecode(request.optionsJson) as Map,
  );
  if (options['espeak_data_directory'] == null) {
    final espeakDataDirectory = _bundledDesktopEspeakDataDirectory();
    if (espeakDataDirectory != null) {
      options['espeak_data_directory'] = espeakDataDirectory;
    }
  }
  final library = ffi.DynamicLibrary.open(request.libraryPath);
  final open = library.lookupFunction<FfiOpenNative, FfiOpenDart>(
    'converter_session_open_per_file_v1',
  );
  final close = library.lookupFunction<FfiFreeSessionNative, FfiFreeSessionDart>(
    'converter_session_free',
  );
  final free = library.lookupFunction<FfiStringNative, FfiStringDart>(
    'converter_string_free',
  );
  final error = library.lookupFunction<FfiLastErrorNative, FfiLastErrorDart>(
    'converter_last_error',
  );
  String readOwned(ffi.Pointer<Utf8> value) {
    if (value == ffi.nullptr) {
      final detail = error();
      final message = detail == ffi.nullptr
          ? 'Rust desktop conversion failed'
          : detail.toDartString();
      if (detail != ffi.nullptr) free(detail);
      throw EmbeddedConversionFailure('RUST_FAILED', message);
    }
    try {
      return value.toDartString();
    } finally {
      free(value);
    }
  }

  return using((arena) {
    final preferences = options['tts_preferences'];
    final versionedSelection = preferences is Map && [preferences['primary'], preferences['secondary']]
        .any((selection) => selection is Map && selection['session'] != null);
    if (versionedSelection || (options['contract_version'] != null && options['contract_version'] != 1)) {
      if (!library.providesSymbol('converter_conversion_options_validate_json_v2')) {
        throw EmbeddedConversionFailure('ABI_UNAVAILABLE', 'The embedded converter lacks version 2 TTS session contracts');
      }
      options.putIfAbsent('contract_version', () => 2);
      final validate = library.lookupFunction<FfiOptionsValidateNative, FfiOptionsValidateDart>('converter_conversion_options_validate_json_v2');
      if (!validate(jsonEncode(options).toNativeUtf8(allocator: arena))) return readOwned(ffi.nullptr);
    }
    final session = open(request.inputPath.toNativeUtf8(allocator: arena));
    if (session == ffi.nullptr) return readOwned(ffi.nullptr);
    try {
      if (!installDesktopPlatformSpeech(library, session, options)) {
        return readOwned(ffi.nullptr);
      }
      final output = request.outputPath.toNativeUtf8(allocator: arena);
      // The explicit Rust FFI owns the directory named by this exact job ID.
      final jobId = Directory(request.outputPath)
          .absolute.uri.pathSegments.where((segment) => segment.isNotEmpty).last;
      final job = jobId.toNativeUtf8(allocator: arena);
      final captured = jsonEncode(options).toNativeUtf8(allocator: arena);
      final control = ffi.Pointer<ffi.Void>.fromAddress(request.controlAddress);
      final convert = library
          .lookupFunction<FfiStreamingConvertNative, FfiStreamingConvertDart>(
            'converter_session_convert_streaming_job_options_json_v1',
          );
      return readOwned(
        convert(
          session,
          output,
          job,
          captured,
          request.chapterStart,
          request.chapterEnd,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
          control,
        ),
      );
    } finally {
      close(session);
    }
  });
}

Future<EbookFulltext> runDesktopParseWorker(
  String libraryPath,
  String inputPath,
  String jobId, {
  bool folded = false,
  String? cacheDirectoryPath,
}) => Isolate.run(
  () => DesktopSessionReader(
    ffi.DynamicLibrary.open(libraryPath),
  ).parseSync(
    inputPath,
    jobId,
    folded,
    cacheDirectoryPath: cacheDirectoryPath,
  ),
);

Future<String> runDesktopModelInstallWorker(
  String libraryPath,
  String modelId,
  String root,
) => Isolate.run(
  () => DesktopTtsModelAdapter(
    library: ffi.DynamicLibrary.open(libraryPath),
  ).installFromCatalog(modelId: modelId, root: root),
);

Future<String> runDesktopManualModelCatalogWorker(
  String libraryPath,
  String root,
) => Isolate.run(
  () => DesktopTtsModelAdapter(
    library: ffi.DynamicLibrary.open(libraryPath),
  ).manualModelsJson(root: root),
);

Future<String> runDesktopModelProbeWorker(
  String libraryPath,
  String modelId,
  String root,
  String? language,
) => Isolate.run(
  () => DesktopTtsModelAdapter(
    library: ffi.DynamicLibrary.open(libraryPath),
  ).probeModel(
    modelId: modelId,
    root: root,
    language: language,
    espeakDataDirectory: _bundledDesktopEspeakDataDirectory() ?? '',
  ),
);

String? _bundledDesktopEspeakDataDirectory() {
  final dataParent = '${File(Platform.resolvedExecutable).parent.path}/data';
  if (!File('$dataParent/espeak-ng-data/phontab').existsSync()) return null;
  return dataParent;
}
