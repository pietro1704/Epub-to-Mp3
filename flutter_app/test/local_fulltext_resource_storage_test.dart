import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// M-02 (Flutter): image bytes live in content-addressed files next to a book's
/// fulltext JSON payload, never inside it; legacy v3 inline payloads lazily
/// migrate on first cold read; warm reads hit a bounded in-memory cache.
void main() {
  const fourMiB = 4 * 1024 * 1024;
  const imageCount = 40;

  Uint8List imageBytes(int index, {int size = fourMiB}) {
    final data = Uint8List(size);
    data.fillRange(0, size, (index * 7 + 3) & 0xFF);
    final header = ByteData.sublistView(data, 0, 4);
    header.setUint32(0, index, Endian.big);
    return data;
  }

  EbookFulltext buildPayload(
    String bookId, {
    required List<Uint8List> images,
  }) {
    final buffer = StringBuffer();
    for (var i = 0; i < images.length; i++) {
      buffer.write(
        '<p><img alt="plate $i" src="data:image/png;base64,${base64Encode(images[i])}"/></p>',
      );
    }
    return EbookFulltext(
      jobId: bookId,
      bookTitle: 'Atlas',
      bookAuthor: 'Author',
      chapters: [
        FulltextChapter(
          index: 0,
          name: 'Plates',
          sourcePath: 'text/plates.xhtml',
          text: 'Plates',
          html: buffer.toString(),
          charCount: 6,
        ),
      ],
    );
  }

  test(
    'payload of 40 x 4 MiB images keeps image bytes out of the JSON file and stays readable',
    () async {
      final dir = await Directory.systemTemp.createTemp('fulltext-m02-large-');
      addTearDown(() => dir.delete(recursive: true));

      final images = [
        for (var i = 0; i < imageCount; i++) imageBytes(i, size: fourMiB),
      ];
      final cache = LocalFulltextCache(
        directoryProvider: () async => dir,
        maxBytes: 256 * 1024 * 1024,
      );
      await cache.save(buildPayload('atlas1', images: images), 'atlas1');

      final jsonFile = File('${dir.path}/atlas1.json');
      expect(jsonFile.existsSync(), isTrue);
      expect(
        jsonFile.lengthSync(),
        lessThan(1024 * 1024),
        reason: 'the JSON payload must hold no image bytes',
      );

      final resourceDir = Directory('${dir.path}/atlas1.resources');
      expect(resourceDir.existsSync(), isTrue);
      final files = resourceDir.listSync().whereType<File>().toList();
      expect(files.length, imageCount);

      // A cold read from a fresh cache instance returns the payload with every
      // content-addressed image file intact.
      final cold = LocalFulltextCache(
        directoryProvider: () async => dir,
        maxBytes: 256 * 1024 * 1024,
      );
      final restored = await cold.read('atlas1');
      expect(restored, isNotNull);
      final html = restored!.chapters.single.html ?? '';
      expect(html, isNot(contains('data:image/png;base64,')));
      for (final index in [0, 17, imageCount - 1]) {
        final digest = sha256.convert(images[index]).toString();
        expect(html, contains('atlas1.resources/$digest'));
        expect(
          File('${resourceDir.path}/$digest').readAsBytesSync(),
          orderedEquals(images[index]),
          reason: 'image $index bytes lost or corrupted',
        );
      }
    },
  );

  test(
    'legacy v3 JSON with inline images is readable and lazily rewritten on first cold read',
    () async {
      final dir = await Directory.systemTemp.createTemp('fulltext-m02-migrate-');
      addTearDown(() => dir.delete(recursive: true));

      const size = 256 * 1024;
      final images = [for (var i = 0; i < 3; i++) imageBytes(i, size: size)];
      final legacy = buildPayload('legacy1', images: images);
      final jsonFile = File('${dir.path}/legacy1.json');
      await jsonFile.writeAsString(
        jsonEncode({...legacy.toJson(), 'readerContentVersion': 3}),
      );
      final oldSize = jsonFile.lengthSync();
      expect(
        oldSize,
        greaterThan(3 * size),
        reason: 'fixture must be an old inline v3 payload',
      );

      final cache = LocalFulltextCache(directoryProvider: () async => dir);
      final restored = await cache.read('legacy1');
      expect(restored, isNotNull);
      final html = restored!.chapters.single.html ?? '';
      expect(html, isNot(contains('data:image/png;base64,')));
      for (final img in images) {
        final digest = sha256.convert(img).toString();
        expect(html, contains('legacy1.resources/$digest'));
        expect(
          File('${dir.path}/legacy1.resources/$digest').readAsBytesSync(),
          orderedEquals(img),
        );
      }

      // On-disk JSON was rewritten without image bytes and bumped beyond v3.
      expect(
        jsonFile.lengthSync(),
        lessThan(size),
        reason: 'old v3 payload was not rewritten without its image bytes',
      );
      final rewritten =
          jsonDecode(await jsonFile.readAsString()) as Map<String, dynamic>;
      expect(rewritten['readerContentVersion'], greaterThan(3));

      // A second cold read still succeeds and resolves every image file.
      final cold = LocalFulltextCache(directoryProvider: () async => dir);
      final again = await cold.read('legacy1');
      expect(again, isNotNull);
      for (final img in images) {
        final digest = sha256.convert(img).toString();
        expect(again!.chapters.single.html, contains('legacy1.resources/$digest'));
      }
    },
  );

  test(
    'bounded memory cache serves warm reads without disk and evicts oldest entries',
    () async {
      final dir = await Directory.systemTemp.createTemp('fulltext-m02-mem-');
      addTearDown(() => dir.delete(recursive: true));

      final cache = LocalFulltextCache(directoryProvider: () async => dir);
      EbookFulltext textBook(String id) => EbookFulltext(
        jobId: id,
        bookTitle: 'Book $id',
        chapters: [FulltextChapter(index: 0, name: 'Ch 1', text: 'Body $id')],
      );

      await cache.save(textBook('mem1'), 'mem1');
      // Remove the on-disk file: a warm read must still hit the memory cache.
      await File('${dir.path}/mem1.json').delete();
      final warm = await cache.read('mem1');
      expect(warm?.bookTitle, 'Book mem1');

      // Filling past the 2-entry memory cache bound evicts the oldest book.
      await cache.save(textBook('mem2'), 'mem2');
      await cache.save(textBook('mem3'), 'mem3');
      expect(
        await cache.read('mem1'),
        isNull,
        reason: 'mem1 should have been evicted from the bounded memory cache',
      );
    },
  );

  test(
    'eviction removes resource files, resave prunes orphans, and missing resource files force a miss',
    () async {
      final dir = await Directory.systemTemp.createTemp('fulltext-m02-life-');
      addTearDown(() => dir.delete(recursive: true));

      final cache = LocalFulltextCache(directoryProvider: () async => dir);
      final img1 = imageBytes(1, size: 64 * 1024);
      final img2 = imageBytes(2, size: 64 * 1024);

      await cache.save(buildPayload('bookA', images: [img1, img2]), 'bookA');
      final resDir = Directory('${dir.path}/bookA.resources');
      expect(resDir.existsSync(), isTrue);
      expect(resDir.listSync().whereType<File>().length, 2);

      // Resaving with only img2 drops img1's file.
      await cache.save(buildPayload('bookA', images: [img2]), 'bookA');
      expect(resDir.listSync().whereType<File>().length, 1);

      // Deleting the resource directory makes a cold read return null so the
      // caller re-parses the EPUB.
      await resDir.delete(recursive: true);
      final cold = LocalFulltextCache(directoryProvider: () async => dir);
      expect(await cold.read('bookA'), isNull);

      // Full eviction removes JSON, resource files, and memory cache entry.
      await cache.save(buildPayload('bookB', images: [img1]), 'bookB');
      final resDirB = Directory('${dir.path}/bookB.resources');
      expect(resDirB.existsSync(), isTrue);
      await cache.evict('bookB');
      expect(File('${dir.path}/bookB.json').existsSync(), isFalse);
      expect(resDirB.existsSync(), isFalse);
      expect(await cache.read('bookB'), isNull);
    },
  );
}
