import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/features/settings/local_audio_storage.dart';

void main() {
  clearAllTests();
  usageAndTemporaryAudioTests();
  test(
    'explicit removal protects active audio, original books and models',
    () async {
      final docs = await Directory.systemTemp.createTemp('audio-storage-');
      addTearDown(() => docs.delete(recursive: true));
      final book = File('${docs.path}/library/book.epub');
      await book.parent.create(recursive: true);
      await book.writeAsString('source');
      final model = File('${docs.path}/tts-models/voice.onnx');
      await model.parent.create(recursive: true);
      await model.writeAsString('model');
      final audio = File('${docs.path}/audiobooks/book/chapter.mp3');
      await audio.parent.create(recursive: true);
      await audio.writeAsBytes([1, 2, 3]);
      final storage = LocalAudioStorage(docs);
      final entry = (await storage.scan()).single;
      expect(entry.bytes, 3);
      expect(await storage.remove(entry, activeIds: {'book'}), false);
      expect(await audio.exists(), true);
      expect(
        await storage.remove(
          const LocalAudioEntry('audiobooks', '../book', 3),
          activeIds: {},
        ),
        false,
      );
      expect(await storage.remove(entry, activeIds: {}), true);
      expect(await audio.exists(), false);
      expect(await book.exists(), true);
      expect(await model.exists(), true);
    },
  );

  test('a book folder without any audio bytes is not listed, like the 16e', () async {
    final docs = await Directory.systemTemp.createTemp('audio-storage-empty-');
    addTearDown(() => docs.delete(recursive: true));
    await Directory('${docs.path}/audiobooks/empty/streaming').create(recursive: true);
    final kept = File('${docs.path}/audiobooks/kept/chapter.mp3');
    await kept.parent.create(recursive: true);
    await kept.writeAsBytes([1]);
    final entries = await LocalAudioStorage(docs).scan();
    expect(entries.map((e) => e.id), ['kept']);
  });

  test('symlink roots never expose or delete external files', () async {
    final root = await Directory.systemTemp.createTemp('audio-symlink-');
    addTearDown(() => root.delete(recursive: true));
    final docs = await Directory('${root.path}/documents').create();
    final outside = await Directory('${root.path}/outside/book')
        .create(recursive: true);
    await File('${outside.path}/audio.mp3').writeAsString('preserve');
    await Link('${docs.path}/audiobooks').create('${root.path}/outside');
    final storage = LocalAudioStorage(docs);
    expect(await storage.scan(), isEmpty);
    expect(
      await storage.remove(
        const LocalAudioEntry('audiobooks', 'book', 8),
        activeIds: {},
      ),
      false,
    );
    expect(await File('${outside.path}/audio.mp3').exists(), true);
  });
}

void clearAllTests() {
  test('clear all removes every inactive download and keeps active audio, books and models', () async {
    final docs = await Directory.systemTemp.createTemp('audio-clear-all-');
    addTearDown(() => docs.delete(recursive: true));
    Future<File> put(String path) async {
      final file = File('${docs.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2]);
      return file;
    }

    final a = await put('audiobooks/a/c.mp3');
    final b = await put('downloads/b/c.mp3');
    final active = await put('audiobooks/live/c.mp3');
    final model = await put('tts-models/voice.onnx');
    final book = await put('library/book.epub');
    final storage = LocalAudioStorage(docs);
    final result = await storage.removeAll(activeIds: {'live'});
    expect(result.removed, 2);
    expect(result.preserved, 1);
    expect(await a.exists(), false);
    expect(await b.exists(), false);
    expect(await active.exists(), true);
    expect(await model.exists(), true);
    expect(await book.exists(), true);
  });
}

void usageAndTemporaryAudioTests() {
  test('usage separates downloaded audiobook audio from temporary generated audio', () async {
    final root = await Directory.systemTemp.createTemp('audio-usage-');
    addTearDown(() => root.delete(recursive: true));
    final docs = await Directory('${root.path}/docs').create();
    final cache = await Directory('${root.path}/cache').create();
    Future<void> put(Directory base, String rel, int len) async {
      final f = File('${base.path}/$rel');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(List<int>.filled(len, 1));
    }

    await put(docs, 'downloads/book-a/ch0.mp3', 100);
    await put(docs, 'audiobooks/book-b/chapter_0.mp3', 200);
    await put(docs, 'audiobooks/book-b/streaming/chapter_1/seg.mp3', 300);
    await put(docs, 'audiobooks/book-c/streaming/chapter_0/seg.mp3', 400);
    await put(docs, 'audiobooks/book-c/listen-c-1/chapter.mp3', 500);
    await put(docs, 'tts-cache/chunk.wav', 60);
    await put(cache, 'epub2mp3-tts/temp.mp3', 40);

    final storage = LocalAudioStorage(docs, cache: cache);
    final usage = await storage.usage(downloadedIds: {'book-b'});
    expect(usage.downloadedBytes, 100 + 200 + 300);
    expect(usage.temporaryBytes, 400 + 500 + 60 + 40);
    expect(usage.totalBytes, 1600);
    expect(usage.fractionOf(3200), closeTo(0.5, 1e-9));
    expect(usage.fractionOf(800), 1.0);
  });

  test('clearTemporaryAudio removes only inactive temporary audio and keeps downloads, books and models', () async {
    final root = await Directory.systemTemp.createTemp('audio-clear-temp-');
    addTearDown(() => root.delete(recursive: true));
    final docs = await Directory('${root.path}/docs').create();
    final cache = await Directory('${root.path}/cache').create();
    Future<File> put(Directory base, String rel) async {
      final f = File('${base.path}/$rel');
      await f.parent.create(recursive: true);
      await f.writeAsBytes([1, 2, 3, 4]);
      return f;
    }

    final downloaded = await put(docs, 'downloads/dl-book/ch0.mp3');
    final offlineStream = await put(docs, 'audiobooks/dl-book/streaming/ch1/a.mp3');
    final tempStream = await put(docs, 'audiobooks/temp-book/streaming/ch0/a.mp3');
    final tempListen = await put(docs, 'audiobooks/dl-book/listen-dl-1/ch0.mp3');
    final activeTemp = await put(docs, 'audiobooks/live-book/streaming/ch0/a.mp3');
    final cacheAudio = await put(cache, 'epub2mp3-tts/sample.mp3');
    final book = await put(docs, 'library/book.epub');
    final model = await put(docs, 'tts-models/voice.onnx');

    final storage = LocalAudioStorage(docs, cache: cache);
    final result = await storage.clearTemporaryAudio(
      activeIds: {'live-book'},
      downloadedIds: {'dl-book'},
    );
    expect(result.removed, greaterThanOrEqualTo(3));
    expect(result.preserved, 1);
    expect(await downloaded.exists(), true);
    expect(await offlineStream.exists(), true);
    expect(await activeTemp.exists(), true);
    expect(await book.exists(), true);
    expect(await model.exists(), true);
    expect(await tempStream.exists(), false);
    expect(await tempListen.exists(), false);
    expect(await cacheAudio.exists(), false);
  });
}
