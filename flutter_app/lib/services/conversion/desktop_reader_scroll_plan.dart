part of 'desktop_embedded_converter.dart';

typedef _ReaderScrollPlanNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

/// Runs one continuous-scroll operation of the shared Rust model
/// (`converter_reader_scroll_plan_json_v1`); null when the library cannot be used.
Future<String?> desktopReaderScrollPlanJson(
  String request, {
  String? libraryPath,
}) {
  final library = libraryPath ?? DesktopEmbeddedConverter._resolveLibraryPath();
  return Isolate.run(() => _readerScrollPlan(library, request));
}

String? _readerScrollPlan(String libraryPath, String request) {
  final library = ffi.DynamicLibrary.open(libraryPath);
  final plan = library
      .lookupFunction<_ReaderScrollPlanNative, _ReaderScrollPlanNative>(
        'converter_reader_scroll_plan_json_v1',
      );
  final free = library.lookupFunction<_StringNative, _StringDart>(
    'converter_string_free',
  );
  final nativeRequest = request.toNativeUtf8();
  try {
    final result = plan(nativeRequest);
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
