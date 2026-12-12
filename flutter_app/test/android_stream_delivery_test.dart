import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_app/services/conversion/embedded_converter.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_test/flutter_test.dart';

// The player may only get ready after it received more audio, or the end of the
// stream, while the first-audio callback is still waiting for it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/embedded_converter_delivery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  late StreamController<dynamic> chunks;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('stream-delivery');
    chunks = StreamController<dynamic>.broadcast();
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await chunks.close();
    await directory.delete(recursive: true);
  });

  Future<void> run(
    int chunkCount,
    bool Function(GrowingChapterAudioSource) playerReady,
  ) async {
    final output = '${directory.path}/chapter';
    final paths = <String>[];
    for (var index = 0; index < chunkCount; index++) {
      final file = File('${directory.path}/chunk-$index.mp3');
      await file.writeAsBytes([0xFF, 0xFB, 0x90, 0x00, index]);
      paths.add(file.path);
    }
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'engineReady': true};
        case 'streamReady':
          return true;
        case 'convert':
          for (var index = 0; index < chunkCount; index++) {
            chunks.add({
              'requestId': output,
              'chapterIndex': 0,
              'chunkIndex': index,
              'path': paths[index],
            });
          }
          await Future<void>.delayed(Duration.zero);
          return '{"audioPath":"${paths.first}","manifest":{"chapters":'
              '[{"sourceIndex":0,"title":"Synthetic"}],"usedSelections":'
              '[{"engine":"piper","model_id":"pt_BR-faber-medium","voice":null}]}}';
      }
      return null;
    });
    final converter = AndroidEmbeddedConverter(
      channel: channel,
      chunkEvents: chunks.stream,
    );
    var ready = false;
    await converter.streamChapter(
      inputPath: '/synthetic.epub',
      outputPath: output,
      chapterIndex: 0,
      onFirstAudio: (source) async {
        for (var attempt = 0; attempt < 200 && !playerReady(source); attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        ready = playerReady(source);
      },
    );
    expect(ready, true, reason: 'the stream stopped behind onFirstAudio');
  }

  test('later chunks arrive while the first-audio callback waits', () async {
    await run(2, (source) => source.chunkCount == 2);
  });

  test('the stream completes while the first-audio callback waits', () async {
    await run(1, (source) => source.isComplete);
  });
}
