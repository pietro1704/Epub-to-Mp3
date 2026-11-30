import 'dart:io';

import 'ocr_word_positions.dart';

typedef OcrCommandRun = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Reads one PDF page with Tesseract, only when `tesseract` and `pdftoppm` are already
/// installed (nothing is installed or downloaded). Languages: every installed one but `osd`.
class LinuxPageOcr {
  LinuxPageOcr({OcrCommandRun? run}) : _run = run ?? Process.run;

  final OcrCommandRun _run;
  String? _languages;

  Future<bool> isAvailable() async {
    try {
      return (await _languageList()).isNotEmpty &&
          (await _run('pdftoppm', ['-v'])).exitCode >= 0;
    } on Object {
      return false;
    }
  }

  Future<String> _languageList() async {
    final cached = _languages;
    if (cached != null) return cached;
    final result = await _run('tesseract', ['--list-langs']);
    final langs = '${result.stdout}'
        .split('\n')
        .map((line) => line.trim())
        .where(
          (line) => line.isNotEmpty && !line.contains(' ') && line != 'osd',
        )
        .toList();
    return _languages = langs.join('+');
  }

  String _words(String text, File tsv) {
    try {
      num width = 0, height = 0;
      final elements = <OcrElement>[];
      for (final line in tsv.readAsLinesSync().skip(1)) {
        final c = line.split('\t');
        if (c.length < 12) continue;
        if (c[0] == '1') {
          width = num.parse(c[8]);
          height = num.parse(c[9]);
        } else if (c[0] == '5') {
          elements.add((
            text: c[11].trim(),
            left: num.parse(c[6]),
            top: num.parse(c[7]),
            width: num.parse(c[8]),
            height: num.parse(c[9]),
          ));
        }
      }
      return ocrWordsJson(text, elements, width, height);
    } on Object {
      return '[]'; // the text is still usable without the highlight
    }
  }

  Future<String?> recognize(String path, int page) async =>
      (await recognizeWords(path, page))?.text;

  Future<OcrReading?> recognizeWords(String path, int page) async {
    Directory? dir;
    try {
      final languages = await _languageList();
      if (languages.isEmpty) return null;
      dir = Directory.systemTemp.createTempSync('pdf-ocr');
      final image = '${dir.path}/page';
      final render = await _run('pdftoppm', [
        '-f',
        '$page',
        '-l',
        '$page',
        '-r',
        '200',
        '-png',
        '-singlefile',
        path,
        image,
      ]);
      if (render.exitCode != 0) return null;
      // One pass writes both the text and the word positions.
      final read = await _run('tesseract', [
        '$image.png',
        image,
        '-l',
        languages,
        'txt',
        'tsv',
      ]);
      if (read.exitCode != 0) return null;
      final text = File('$image.txt').readAsStringSync().trim();
      if (text.isEmpty) return null;
      return (text: text, words: _words(text, File('$image.tsv')));
    } on Object {
      return null;
    } finally {
      try {
        dir?.deleteSync(recursive: true);
      } on Object {
        // best effort
      }
    }
  }
}
