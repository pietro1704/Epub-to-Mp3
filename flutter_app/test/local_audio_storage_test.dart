import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/features/settings/local_audio_storage.dart';

void main() {
  clearAllTests();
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
