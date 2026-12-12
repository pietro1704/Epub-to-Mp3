import 'dart:ffi' as ffi;
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'converter_core_json.dart';
import 'desktop_ffi_bindings.dart';
import 'linux_page_ocr.dart';
import 'pdf_ocr_preparer.dart';
import 'windows_page_ocr.dart';

typedef _PdfOcrPagesNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _PdfOcrSetNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);

/// `{"pages": [n, ...]}`: the PDF pages a platform OCR must read; null when unusable.
Future<String?> desktopPdfImagePagesJson(String path, {String? libraryPath}) {
  final library = libraryPath ?? converterLibraryPath();
  return Isolate.run(() {
    final lib = ffi.DynamicLibrary.open(library);
    final pages = lib.lookupFunction<_PdfOcrPagesNative, _PdfOcrPagesNative>(
      'converter_pdf_image_pages_json_v1',
    );
    final free = lib.lookupFunction<FfiStringNative, FfiStringDart>(
      'converter_string_free',
    );
    final nativePath = path.toNativeUtf8();
    try {
      final result = pages(nativePath);
      if (result == ffi.nullptr) return null;
      try {
        return result.toDartString();
      } finally {
        free(result);
      }
    } finally {
      malloc.free(nativePath);
    }
  });
}

/// Stores the OCR text of one 1-based PDF page in the Rust-owned sidecar; blank text clears.
Future<String?> desktopPdfOcrPageSet(
  String path,
  int page,
  String? text, {
  String? libraryPath,
}) => _desktopPdfOcrWrite(
  'converter_pdf_ocr_page_set_json_v1',
  path,
  page,
  text,
  libraryPath,
);

/// Stores the word boxes of one OCR page next to its text.
Future<String?> desktopPdfOcrPageWordsSet(
  String path,
  int page,
  String words, {
  String? libraryPath,
}) => _desktopPdfOcrWrite(
  'converter_pdf_ocr_page_words_set_json_v1',
  path,
  page,
  words,
  libraryPath,
);

Future<String?> _desktopPdfOcrWrite(
  String symbol,
  String path,
  int page,
  String? text,
  String? libraryPath,
) {
  final library = libraryPath ?? converterLibraryPath();
  return Isolate.run(() {
    final lib = ffi.DynamicLibrary.open(library);
    final set = lib.lookupFunction<_PdfOcrSetNative, _PdfOcrSetNative>(symbol);
    final free = lib.lookupFunction<FfiStringNative, FfiStringDart>(
      'converter_string_free',
    );
    final nativePath = path.toNativeUtf8();
    final nativePage = '$page'.toNativeUtf8();
    final nativeText = text?.toNativeUtf8() ?? ffi.nullptr;
    try {
      final result = set(nativePath, nativePage, nativeText);
      if (result == ffi.nullptr) return null;
      try {
        return result.toDartString();
      } finally {
        free(result);
      }
    } finally {
      malloc.free(nativePath);
      malloc.free(nativePage);
      if (nativeText != ffi.nullptr) malloc.free(nativeText);
    }
  });
}

/// The desktop scanned-PDF reader: Tesseract on Linux, Windows.Media.Ocr on Windows.
PdfOcrPreparer desktopPdfOcrPreparer(String libraryPath) {
  final windows = Platform.isWindows;
  final linux = LinuxPageOcr();
  final win = WindowsPageOcr();
  return PdfOcrPreparer.withWords(
    available: windows ? win.isAvailable : linux.isAvailable,
    listPages: (path) async {
      final raw = await desktopPdfImagePagesJson(
        path,
        libraryPath: libraryPath,
      );
      final pages = (jsonDecode(raw ?? '{}') as Map)['pages'] as List? ?? [];
      return pages.cast<num>().map((page) => page.toInt()).toList();
    },
    read: windows ? win.recognizeWords : linux.recognizeWords,
    storeText: (path, page, text) =>
        desktopPdfOcrPageSet(path, page, text, libraryPath: libraryPath),
    storeWords: (path, page, words) =>
        desktopPdfOcrPageWordsSet(path, page, words, libraryPath: libraryPath),
  );
}
