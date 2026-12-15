import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_word_positions.dart';
import 'pdf_ocr_sidecar.dart';

typedef PdfOcrListPages = Future<List<int>> Function(String path);
typedef PdfOcrRecognize = Future<String?> Function(String path, int page);
typedef PdfOcrStore = Future<void> Function(String path, int page, String text);

/// Reads a stored page again and writes only its word boxes, aligned to [text].
typedef PdfOcrRebox = Future<void> Function(String path, int page, String text);

/// The page being read by OCR right now (`page`, `total`), or null. The screens that wait for
/// the book show it ("Recognizing text: page N of M").
final ValueNotifier<({int page, int total})?> pdfOcrProgress = ValueNotifier(
  null,
);

/// The one OCR preparation both transports run before a per-file parse, publishing the page being
/// read on [pdfOcrProgress]. A folded (structure-only) parse never prepares OCR.
Future<void> preparePdfForParse(PdfOcrPreparer? ocr, String inputPath) async {
  if (ocr == null) return;
  try {
    await ocr.prepare(
      inputPath,
      onProgress: (page, total) =>
          pdfOcrProgress.value = (page: page, total: total),
    );
  } finally {
    pdfOcrProgress.value = null;
  }
}

/// Reads the image-only pages of a PDF with the platform OCR and hands the text to the Rust
/// core (a sidecar it reads on open). Pages already stored are not read again; a page that
/// fails or reads blank is skipped so the rest of the book still opens.
class PdfOcrPreparer {
  PdfOcrPreparer({
    required this.listPages,
    required this.recognize,
    required this.store,
    this.available,
    this.rebox,
  });

  /// A platform OCR that also returns word positions: the text is stored first, then the
  /// boxes that drive the narration highlight.
  factory PdfOcrPreparer.withWords({
    required PdfOcrListPages listPages,
    required Future<OcrReading?> Function(String path, int page) read,
    required PdfOcrStore storeText,
    required PdfOcrStore storeWords,
    Future<bool> Function()? available,
  }) => PdfOcrPreparer(
    available: available,
    listPages: listPages,
    recognize: (path, page) async {
      final reading = await read(path, page);
      if (reading == null) return null;
      _pendingWords['$path#$page'] = reading.words;
      return reading.text;
    },
    rebox: (path, page, text) async {
      final reading = await read(path, page);
      if (reading == null) return;
      final words = alignWords(reading.words, reading.text, text);
      if (words != '[]') await storeWords(path, page, words);
    },
    store: (path, page, text) async {
      await storeText(path, page, text);
      final words = _pendingWords.remove('$path#$page');
      if (words != null && words != '[]') {
        try {
          await storeWords(path, page, words);
        } on Object {
          // The text is stored; only the narration highlight is lost.
        }
      }
    },
  );

  factory PdfOcrPreparer.android(
    MethodChannel channel,
  ) => PdfOcrPreparer.withWords(
    listPages: (path) async {
      final raw = await channel.invokeMethod<String>('pdfImagePages', {
        'path': path,
      });
      final pages = (jsonDecode(raw ?? '{}') as Map)['pages'] as List? ?? [];
      return pages.cast<num>().map((page) => page.toInt()).toList();
    },
    read: (path, page) async {
      final raw = await channel.invokeMapMethod<String, String>(
        'pdfOcrPageWords',
        {'path': path, 'page': page},
      );
      final text = raw?['text'];
      return text == null ? null : (text: text, words: raw!['words'] ?? '[]');
    },
    storeText: (path, page, text) => channel.invokeMethod<String>(
      'pdfOcrPageSet',
      {'path': path, 'page': '$page', 'text': text},
    ),
    storeWords: (path, page, words) => channel.invokeMethod<String>(
      'pdfOcrPageWordsSet',
      {'path': path, 'page': '$page', 'words': words},
    ),
  );

  static final Map<String, String> _pendingWords = {};
  static final Set<String> _reboxTried = {};

  final PdfOcrListPages listPages;
  final PdfOcrRecognize recognize;
  final PdfOcrStore store;
  final PdfOcrRebox? rebox;

  /// Moves the word boxes of a fresh reading ([newText]) onto the text already stored, so the
  /// narration offsets that were computed on the stored text stay valid.
  static String alignWords(String wordsJson, String newText, String stored) {
    final out = <Map>[];
    var cursor = 0;
    for (final w in (jsonDecode(wordsJson) as List).cast<Map>()) {
      final start = (w['start'] as num).toInt();
      final length = (w['length'] as num).toInt();
      if (start < 0 || start + length > newText.length) continue;
      final at = stored.indexOf(
        newText.substring(start, start + length),
        cursor,
      );
      if (at < 0) continue;
      cursor = at + length;
      out.add({...w, 'start': at});
    }
    return jsonEncode(out);
  }

  /// Reads again, one page at a time and once per page, the stored pages that have no word boxes
  /// (recognised by an earlier build). Meant to run in the background after the book opens.
  Future<int> reboxMissing(String path) async {
    final redo = rebox;
    if (redo == null) return 0;
    final Map<String, String> pages;
    final Set<String> boxed;
    try {
      final map = PdfOcrSidecar.read(path);
      pages = {
        for (final e in (map['pages'] as Map).entries) '${e.key}': '${e.value}',
      };
      boxed = ((map['words'] as Map?)?.keys ?? const [])
          .map((k) => '$k')
          .toSet();
    } on Object {
      return 0;
    }
    var done = 0;
    for (final e in pages.entries) {
      if (boxed.contains(e.key) || !_reboxTried.add('$path#${e.key}')) continue;
      try {
        await redo(path, int.parse(e.key), e.value);
        done++;
      } on Object {
        continue;
      }
    }
    return done;
  }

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
      final map = PdfOcrSidecar.read(path);
      return (map['pages'] as Map).keys.map((k) => int.parse('$k')).toSet();
    } on Object {
      return {};
    }
  }
}
