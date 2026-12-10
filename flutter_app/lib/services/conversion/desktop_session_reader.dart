import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' show Directory;

import 'package:ffi/ffi.dart';

import '../../features/reader/epub_reader_resources.dart';
import '../../models/ebook_fulltext.dart';
import 'desktop_ffi_bindings.dart';
import 'embedded_converter.dart';

/// Synchronous converter-ffi session reads (book metadata, structure) on the calling
/// isolate; the desktop converter runs them inside worker isolates.
final class DesktopSessionReader {
  DesktopSessionReader(this._library) {
    _open = _library.lookupFunction<FfiOpenNative, FfiOpenDart>(
      'converter_session_open_per_file_v1',
    );
    _metadata = _library.lookupFunction<FfiMetadataNative, FfiMetadataDart>(
      'converter_session_metadata_json',
    );
    _freeSession = _library
        .lookupFunction<FfiFreeSessionNative, FfiFreeSessionDart>(
          'converter_session_free',
        );
    _freeString = _library.lookupFunction<FfiStringNative, FfiStringDart>(
      'converter_string_free',
    );
    _lastError = _library.lookupFunction<FfiLastErrorNative, FfiLastErrorDart>(
      'converter_last_error',
    );
  }

  final ffi.DynamicLibrary _library;
  late final FfiOpenDart _open;
  late final FfiMetadataDart _metadata;
  late final FfiFreeSessionDart _freeSession;
  late final FfiStringDart _freeString;
  late final FfiLastErrorDart _lastError;

  String error() {
    final pointer = _lastError();
    if (pointer == ffi.nullptr) return 'converter-ffi operation failed';
    final value = pointer.toDartString();
    _freeString(pointer);
    return value;
  }

  T withSession<T>(
    String path,
    T Function(ffi.Pointer<FfiNativeSession>) action, {
    bool folded = false,
  }) {
    final open = folded
        ? _library.lookupFunction<FfiOpenNative, FfiOpenDart>(
            'converter_session_open',
          )
        : _open;
    final pathPtr = path.toNativeUtf8();
    try {
      final session = open(pathPtr);
      if (session == ffi.nullptr) {
        throw EmbeddedConversionFailure('RUST_OPEN_FAILED', error());
      }
      try {
        return action(session);
      } finally {
        _freeSession(session);
      }
    } finally {
      calloc.free(pathPtr);
    }
  }

  String readString(ffi.Pointer<Utf8> pointer) {
    if (pointer == ffi.nullptr) {
      throw EmbeddedConversionFailure('RUST_FAILED', error());
    }
    final value = pointer.toDartString();
    _freeString(pointer);
    return value;
  }

  EbookFulltext parseSync(
    String inputPath,
    String jobId,
    bool folded, {
    String? cacheDirectoryPath,
  }) {
    return withSession(inputPath, (session) {
      final raw = readString(_metadata(session));
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded['jobId'] = jobId;
      return EbookFulltext.fromJson(
        EpubReaderResources.enrichSync(
          decoded,
          inputPath,
          cacheDirectory: cacheDirectoryPath == null
              ? null
              : Directory(cacheDirectoryPath),
          bookId: jobId,
        ),
      );
    }, folded: folded);
  }

  Map<String, dynamic> structureSync(String path) {
    // Looked up on use: libraries built before this export still open for everything else.
    final structure = _library
        .lookupFunction<FfiMetadataNative, FfiMetadataDart>(
          'converter_session_structure_json',
        );
    return withSession(
      path,
      (session) =>
          jsonDecode(readString(structure(session))) as Map<String, dynamic>,
    );
  }
}
