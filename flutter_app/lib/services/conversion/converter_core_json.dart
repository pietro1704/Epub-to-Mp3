import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _AlignmentNative =
    ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Uint8>, ffi.UintPtr);
typedef _AlignmentDart =
    ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Uint8>, int);
typedef _JsonNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _FreeDart = void Function(ffi.Pointer<Utf8>);

/// Where the converter library of this platform lives. Android loads it with the app;
/// `EPUB2MP3_CONVERTER_FFI` overrides it (tests, development builds).
String converterLibraryPath() {
  final override = Platform.environment['EPUB2MP3_CONVERTER_FFI'];
  if (override != null && override.isNotEmpty) return override;
  if (Platform.isAndroid) return 'libconverter_ffi.so';
  final executableDirectory = File(Platform.resolvedExecutable).parent.path;
  if (Platform.isWindows) return '$executableDirectory/converter_ffi.dll';
  if (Platform.isMacOS) return 'libconverter_ffi.dylib';
  return '$executableDirectory/lib/libconverter_ffi.so';
}

/// The JSON readers of converter-core that every client shares: the word timing embedded in an
/// MP3 and the placement of PDF pages on the narration.
class ConverterCoreJson {
  ConverterCoreJson(ffi.DynamicLibrary library)
    : _alignment = library.lookupFunction<_AlignmentNative, _AlignmentDart>(
        'converter_speech_alignment_json_v1',
      ),
      _readingMap = library.lookupFunction<_JsonNative, _JsonNative>(
        'converter_pdf_reading_map_json_v1',
      ),
      _free = library.lookupFunction<_FreeNative, _FreeDart>(
        'converter_string_free',
      );

  final _AlignmentDart _alignment;
  final _JsonNative _readingMap;
  final _FreeDart _free;

  static ConverterCoreJson? _shared;

  /// The library of this platform, opened on first use.
  static ConverterCoreJson get shared =>
      _shared ??= ConverterCoreJson(
        ffi.DynamicLibrary.open(converterLibraryPath()),
      );

  /// Replaces [shared] (tests); null restores the platform library.
  static set shared(ConverterCoreJson? value) => _shared = value;

  /// Whether [shared] can be opened here.
  static bool get available {
    try {
      shared;
      return true;
    } on Object {
      return false;
    }
  }

  /// The validated passages of the whole ID3 tag [tag], or null when it carries no valid timing.
  List<Map<String, dynamic>>? speechAlignment(Uint8List tag) {
    final bytes = malloc<ffi.Uint8>(tag.isEmpty ? 1 : tag.length);
    try {
      bytes.asTypedList(tag.length).setAll(0, tag);
      final json = _take(_alignment(bytes, tag.length));
      if (json == null) return null;
      final value = jsonDecode(json);
      if (value is! List) return null;
      return [
        for (final passage in value)
          if (passage is Map) Map<String, dynamic>.from(passage),
      ];
    } finally {
      malloc.free(bytes);
    }
  }

  /// The response of `converter_pdf_reading_map_json_v1` for [request].
  Map<String, dynamic> pdfReadingMap(Map<String, dynamic> request) {
    final text = jsonEncode(request).toNativeUtf8();
    try {
      final json = _take(_readingMap(text));
      if (json == null) throw StateError('converter-core rejected the PDF reading map request');
      return Map<String, dynamic>.from(jsonDecode(json) as Map);
    } finally {
      malloc.free(text);
    }
  }

  String? _take(ffi.Pointer<Utf8> result) {
    if (result == ffi.nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      _free(result);
    }
  }
}
