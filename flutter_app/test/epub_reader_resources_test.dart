import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/features/reader/epub_reader_resources.dart';

void main() {
  percentEncodedResources();
  rustReaderBookResources();
  test(
    'adds presentation resources without changing Rust source identity or text',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'reader-resources-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final archive = Archive();
      void add(String name, List<int> bytes) =>
          archive.addFile(ArchiveFile(name, bytes.length, bytes));
      add(
        'OPS/chapter.xhtml',
        utf8.encode(
          '<html><head><link rel="stylesheet" href="style.css"/></head><body><p>Original <em>text</em>.</p><img src="images/cover.png"/></body></html>',
        ),
      );
      add('OPS/style.css', utf8.encode('p { font-style: italic; }'));
      add('OPS/images/cover.png', [1, 2, 3]);
      final path = '${directory.path}/book.epub';
      File(path).writeAsBytesSync(ZipEncoder().encode(archive));
      final chapter = <String, dynamic>{
        'index': 7,
        'sourcePath': 'OPS/chapter.xhtml',
        'text': 'Original text.',
      };
      final result = await EpubReaderResources.enrich({
        'title': 'Book',
        'chapters': [chapter],
      }, path);
      final enriched = (result['chapters'] as List).single as Map;
      expect(enriched['index'], 7);
      expect(enriched['text'], 'Original text.');
      expect(enriched['html'], contains('<em>text</em>'));
      expect(enriched['html'], contains('data:image/png;base64,AQID'));
      expect(enriched['css'], contains('font-style: italic'));
      expect(result['bookTitle'], 'Book');
    },
  );
  test('an <img> with single-quoted src is embedded like a double-quoted one', () async {
    final directory = await Directory.systemTemp.createTemp('reader-resources-sq-');
    addTearDown(() => directory.delete(recursive: true));
    final archive = Archive();
    void add(String name, List<int> bytes) => archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add(
      'OPS/chapter.xhtml',
      utf8.encode("<html><body><p>Text.</p><img src='images/a.png' alt='sq'/><img src=\"images/a.png\" alt=\"dq\"/></body></html>"),
    );
    add('OPS/images/a.png', [1, 2, 3]);
    final path = '${directory.path}/book.epub';
    File(path).writeAsBytesSync(ZipEncoder().encode(archive));
    final result = await EpubReaderResources.enrich({
      'title': 'Book',
      'chapters': [
        {'index': 0, 'sourcePath': 'OPS/chapter.xhtml', 'text': 'Text.', 'textChars': 5},
      ],
    }, path);
    final html = ((result['chapters'] as List).single as Map)['html'] as String;
    expect(RegExp('data:image/png;base64,AQID').allMatches(html).length, 2);
    expect(html, isNot(contains('images/a.png')));
  });
  test('an SVG <image> (cover page style) is embedded like an <img>', () async {
    final directory = await Directory.systemTemp.createTemp('reader-resources-svg-');
    addTearDown(() => directory.delete(recursive: true));
    final archive = Archive();
    void add(String name, List<int> bytes) => archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add(
      'OPS/chapter.xhtml',
      utf8.encode(
        '<html xmlns:xlink="http://www.w3.org/1999/xlink"><body><p>Text.</p>'
        '<svg viewBox="0 0 10 10"><image xlink:href="images/a.png" width="10" height="10"/></svg>'
        '<svg viewBox="0 0 10 10"><image href="images/a.png" width="10" height="10"/></svg></body></html>',
      ),
    );
    add('OPS/images/a.png', [1, 2, 3]);
    final path = '${directory.path}/book.epub';
    File(path).writeAsBytesSync(ZipEncoder().encode(archive));
    final result = await EpubReaderResources.enrich({
      'title': 'Book',
      'chapters': [
        {'index': 0, 'sourcePath': 'OPS/chapter.xhtml', 'text': 'Text.', 'textChars': 5},
      ],
    }, path);
    final html = ((result['chapters'] as List).single as Map)['html'] as String;
    expect(RegExp('data:image/png;base64,AQID').allMatches(html).length, 2);
    expect(html, isNot(contains('images/a.png')));
  });
}

// Apple #2077: hrefs are URLs, ZIP entry names are not.
void percentEncodedResources() {
  test('percent-encoded image and stylesheet hrefs reach their ZIP entries', () {
    final directory = Directory.systemTemp.createTempSync('reader-resources-pct-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add(
      'OPS/my text/chapter.xhtml',
      utf8.encode(
        '<html><head><link rel="stylesheet" href="../est%C3%ADlo%201.css"/></head><body><img src="../im%C3%A1genes/capa%20azul.png"/></body></html>',
      ),
    );
    add('OPS/estílo 1.css', utf8.encode('p { font-style: italic; }'));
    add('OPS/imágenes/capa azul.png', [1, 2, 3]);
    final path = '${directory.path}/book.epub';
    File(path).writeAsBytesSync(ZipEncoder().encode(archive));
    final result = EpubReaderResources.enrichSync({
      'chapters': [
        <String, dynamic>{'index': 0, 'sourcePath': 'OPS/my text/chapter.xhtml'},
      ],
    }, path);
    final chapter = (result['chapters'] as List).single as Map;
    expect(chapter['html'], contains('data:image/png;base64,AQID'));
    expect(chapter['css'], contains('italic'));
  });
}

// Audit B7: the markup, CSS and images come from the Rust reader book when it is available.
void rustReaderBookResources() {
  test('chapters Rust returned take its markup and CSS; others keep the Dart walk', () {
    final directory = Directory.systemTemp.createTempSync('reader-resources-rust-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add('OPS/b.xhtml', utf8.encode('<html><body><img src="x.png"/></body></html>'));
    add('OPS/x.png', [1, 2, 3]);
    final path = '${directory.path}/book.epub';
    File(path).writeAsBytesSync(ZipEncoder().encode(archive));
    final asked = <String>[];
    final result = EpubReaderResources.enrichSync(
      {
        'chapters': [
          <String, dynamic>{'index': 1, 'sourcePath': 'OPS/a.xhtml', 'textChars': 5},
          <String, dynamic>{'index': 2, 'sourcePath': 'OPS/b.xhtml', 'textChars': 7},
        ],
      },
      path,
      readerBook: (p) {
        asked.add(p);
        return {
          'chapters': [
            {'sourcePath': 'OPS/a.xhtml', 'html': '<p>Rust</p>', 'css': 'p{color:red}'},
          ],
        };
      },
    );
    final chapters = (result['chapters'] as List).cast<Map>();
    expect(asked, [path]);
    expect(chapters[0]['html'], '<p>Rust</p>');
    expect(chapters[0]['css'], 'p{color:red}');
    expect(chapters[0]['charCount'], 5);
    expect(chapters[1]['html'], contains('data:image/png;base64,AQID'));
  });

  test('a library without the reader book leaves the Dart walk in charge', () {
    final result = EpubReaderResources.enrichSync(
      {'chapters': <dynamic>[]},
      '/missing.epub',
      readerBook: (_) => null,
    );
    expect(result['chapters'], isEmpty);
  });
}
