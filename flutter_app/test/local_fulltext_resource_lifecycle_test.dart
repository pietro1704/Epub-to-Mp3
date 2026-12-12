import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/epub_reader_resources.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_resources.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('resource paths cannot escape the cache directory', () async {
    final dir = await Directory.systemTemp.createTemp('fulltext-m02-sec-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = LocalFulltextCache(directoryProvider: () async => dir);

    for (final bad in [
      '../../etc/passwd',
      'book1.resources/../other',
      'fulltext-resource://book1.resources/not-a-sha256',
      'fulltext-resource://../etc/passwd',
      'fulltext-resource://book-1.resources/${'a' * 64}',
      'fulltext-resource://.resources/${'a' * 64}',
      'fulltext-resource://book1.resources/${'a' * 64}/extra',
    ]) {
      expect(resolveFulltextResourceFile(dir, bad), isNull, reason: bad);
      expect(await cache.resourceFile(bad), isNull, reason: bad);
    }

    final valid = 'fulltext-resource://Book1.resources/${'a' * 64}';
    expect(resolveFulltextResourceFile(dir, valid)?.path, '${dir.path}/Book1.resources/${'a' * 64}');
  });

  test('warm memory cache cost counts text not externalized image bytes and enforces maxMemoryBytes', () async {
    final dir = await Directory.systemTemp.createTemp('fulltext-m02-cost-');
    addTearDown(() => dir.delete(recursive: true));

    final bigImage = Uint8List(512 * 1024)..fillRange(0, 512 * 1024, 9);
    final inline = EbookFulltext(
      jobId: 'Book1',
      chapters: [
        FulltextChapter(
          index: 0,
          text: 'Text',
          html: '<p><img src="data:image/png;base64,${base64Encode(bigImage)}"/></p>',
        ),
      ],
    );
    expect(fulltextMemoryCost(inline), greaterThan(512 * 1024));

    final cache = LocalFulltextCache(
      directoryProvider: () async => dir,
      maxMemoryEntries: 4,
      maxMemoryBytes: 2048,
    );
    await cache.save(inline, 'Book1');
    expect(cache.memoryCacheLength, 1);
    expect(cache.memoryCacheBytes, lessThan(1024));

    // A book whose text alone exceeds maxMemoryBytes is not retained in memory,
    // and adding two 1500-byte books evicts the oldest to stay under 2048 bytes.
    final mediumA = EbookFulltext(
      jobId: 'MedA',
      chapters: [FulltextChapter(index: 0, text: 'a' * 1500)],
    );
    final mediumB = EbookFulltext(
      jobId: 'MedB',
      chapters: [FulltextChapter(index: 0, text: 'b' * 1500)],
    );
    await cache.save(mediumA, 'MedA');
    await cache.save(mediumB, 'MedB');
    expect(cache.memoryCacheBytes, lessThanOrEqualTo(2048));
    expect(cache.inMemoryPayload('MedB'), isNotNull);
    expect(cache.inMemoryPayload('MedA'), isNull);
  });

  test('EpubReaderResources writes > 32 KiB images straight to files and keeps <= 32 KiB inline', () async {
    final dir = await Directory.systemTemp.createTemp('fulltext-m02-epub-');
    addTearDown(() => dir.delete(recursive: true));

    final largeBytes = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 42);
    final smallBytes = [1, 2, 3, 4];
    final chBytes = utf8.encode(
      '<html><body>'
      '<img src="images/big.png"/>'
      '<img src="images/small.png"/>'
      '</body></html>',
    );
    final archive = Archive()
      ..addFile(ArchiveFile('OPS/ch.xhtml', chBytes.length, chBytes))
      ..addFile(ArchiveFile('OPS/images/big.png', largeBytes.length, largeBytes))
      ..addFile(ArchiveFile('OPS/images/small.png', smallBytes.length, smallBytes));
    final epubPath = '${dir.path}/sample.epub';
    File(epubPath).writeAsBytesSync(ZipEncoder().encode(archive));

    final cacheDir = Directory('${dir.path}/cache')..createSync();
    final result = await EpubReaderResources.enrich(
      {
        'title': 'Sample',
        'chapters': [
          {'index': 0, 'sourcePath': 'OPS/ch.xhtml', 'text': 'Body', 'textChars': 4},
        ],
      },
      epubPath,
      cacheDirectory: cacheDir,
      bookId: 'Book_9',
    );
    final html = ((result['chapters'] as List).single as Map)['html'] as String;
    final digest = sha256.convert(largeBytes).toString();
    expect(html, contains('fulltext-resource://Book9.resources/$digest'));
    expect(html, contains('data:image/png;base64,${base64Encode(smallBytes)}'));
    expect(
      File('${cacheDir.path}/Book9.resources/$digest').readAsBytesSync(),
      orderedEquals(largeBytes),
    );
  });

  testWidgets('ReaderHtmlChapterContent renders externalized fulltext-resource:// images', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = MirrorAppSettings(await SharedPreferences.getInstance());
    final dir = Directory.systemTemp.createTempSync('fulltext-m02-render-');
    addTearDown(() => dir.deleteSync(recursive: true));

    final pngBytes = File('test/fixtures/reader_image_400x240.png').readAsBytesSync();
    final uri = writeContentAddressedResourceSync(dir, 'Render1', pngBytes);
    final expectedFile = resolveFulltextResourceFile(dir, uri)!;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 400,
              child: ReaderHtmlChapterContent(
                html:
                    '<p><img alt="map" src="$uri"/></p>'
                    '<svg viewBox="0 0 400 240"><image xlink:href="$uri"/></svg>',
                maxImageHeight: 120,
                resolveResourceFile: (ref) => resolveFulltextResourceFile(dir, ref),
                settings: settings,
                bg: Colors.white,
                fg: Colors.black,
                bodyStyle: const TextStyle(fontSize: 18),
                headingStyle: const TextStyle(fontSize: 24),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final images = find.byType(Image);
    expect(images, findsNWidgets(2));
    for (final widget in tester.widgetList<Image>(images)) {
      expect(widget.image, isA<FileImage>());
      expect((widget.image as FileImage).file.path, expectedFile.path);
    }
    final constrained = find.ancestor(
      of: images.first,
      matching: find.byWidgetPredicate(
        (w) => w is ConstrainedBox && w.constraints.maxHeight == 120.0,
      ),
    );
    expect(constrained, findsOneWidget);
  });
}
