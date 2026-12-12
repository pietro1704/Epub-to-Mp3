import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'converter_core_json.dart';
import 'desktop_ffi_bindings.dart';

typedef _ExportMp3Native = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

/// Runs the Rust MP3 export for [requestJson]; returns the `{"files": [...]}` JSON, or null
/// when Rust refused the request.
Future<String?> desktopExportMp3Json(
  String requestJson, {
  String? libraryPath,
}) {
  final library = libraryPath ?? converterLibraryPath();
  return Isolate.run(() => _exportMp3(library, requestJson));
}

String? _exportMp3(String libraryPath, String requestJson) {
  final library = ffi.DynamicLibrary.open(libraryPath);
  final export = library
      .lookupFunction<_ExportMp3Native, _ExportMp3Native>(
        'converter_export_mp3_json_v1',
      );
  final free = library.lookupFunction<FfiStringNative, FfiStringDart>(
    'converter_string_free',
  );
  final nativeRequest = requestJson.toNativeUtf8();
  try {
    final result = export(nativeRequest);
    if (result == ffi.nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      free(result);
    }
  } finally {
    malloc.free(nativeRequest);
  }
}
