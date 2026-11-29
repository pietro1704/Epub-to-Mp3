import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef PdfOcrListPages = Future<List<int>> Function(String path);
typedef PdfOcrRecognize = Future<String?> Function(String path, int page);
typedef PdfOcrStore = Future<void> Function(String path, int page, String text);

/// The page being read by OCR right now (`page`, `total`), or null. The screens that wait for
/// the book show it ("Recognizing text: page N of M").
final ValueNotifier<({int page, int total})?> pdfOcrProgress = ValueNotifier(
  null,
);

/// Reads the image-only pages of a PDF with the platform OCR and hands the text to the Rust
/// core (a sidecar it reads on open). Pages already stored are not read again; a page that
/// fails or reads blank is skipped so the rest of the book still opens.
class PdfOcrPreparer {
  PdfOcrPreparer({
    required this.listPages,
    required this.recognize,
    required this.store,
    this.available,
  });

  factory PdfOcrPreparer.android(MethodChannel channel) => PdfOcrPreparer(
    listPages: (path) async {
      final raw = await channel.invokeMethod<String>('pdfImagePages', {
        'path': path,
      });
      final pages = (jsonDecode(raw ?? '{}') as Map)['pages'] as List? ?? [];
      return pages.cast<num>().map((page) => page.toInt()).toList();
    },
    recognize: (path, page) async {
      final raw = await channel.invokeMapMethod<String, String>(
        'pdfOcrPageWords',
        {'path': path, 'page': page},
      );
      if (raw == null) return null;
      _pendingWords['$path#$page'] = raw['words'] ?? '[]';
      return raw['text'];
    },
    store: (path, page, text) async {
      await channel.invokeMethod<String>('pdfOcrPageSet', {
        'path': path,
        'page': '$page',
        'text': text,
      });
      final words = _pendingWords.remove('$path#$page');
      if (words != null && words != '[]') {
        try {
          await channel.invokeMethod<String>('pdfOcrPageWordsSet', {
            'path': path,
            'page': '$page',
            'words': words,
          });
        } on Object {
          // The text is stored; only the narration highlight is lost.
        }
      }
    },
  );

  static final Map<String, String> _pendingWords = {};

  final PdfOcrListPages listPages;
  final PdfOcrRecognize recognize;
  final PdfOcrStore store;

  /// When set and false, nothing is read (the platform OCR is not installed).
  final Future<bool> Function()? available;

  /// Returns how many pages were newly read.
  Future<int> prepare(
    String path, {
    void Function(int page, int total)? onProgress,
  }) async {
    if (!path.toLowerCase().endsWith('.pdf')) return 0;
    if (available != null && !await available!()) return 0;
    final done = _storedPages(path);
    var read = 0;
    final List<int> pages;
    try {
      pages = await listPages(path);
    } on Object {
      return 0; // the open itself reports an unreadable PDF
    }
    final todo = [
      for (final page in pages)
        if (!done.contains(page)) page,
    ];
    for (final page in todo) {
      onProgress?.call(page, todo.length);
      try {
        final text = (await recognize(path, page))?.trim() ?? '';
        if (text.isEmpty) continue;
        await store(path, page, text);
        read++;
      } on Exception {
        continue;
      } on Error {
        continue;
      }
    }
    return read;
  }

  Set<int> _storedPages(String path) {
    try {
      final map = jsonDecode(File('$path.ocr.json').readAsStringSync()) as Map;
      return (map['pages'] as Map).keys.map((k) => int.parse('$k')).toSet();
    } on Object {
      return {};
    }
  }
}
