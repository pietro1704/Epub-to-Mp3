import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'cancellation during stream handshake never starts JNI conversion',
    () async {
      const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
      final events = StreamController<dynamic>.broadcast();
      final handshake = Completer<bool>();
      final waiting = Completer<void>();
      var conversions = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'status') return {'engineReady': true};
            if (call.method == 'cancelConversion') return null;
            if (call.method == 'streamReady') {
              waiting.complete();
              return handshake.future;
            }
            conversions++;
            return null;
          });
      final converter = AndroidEmbeddedConverter(
        channel: channel,
        chunkEvents: events.stream,
      );
      final conversion = converter.streamChapter(
        inputPath: '/book.epub',
        outputPath: '/request-unique',
        chapterIndex: 4,
        onFirstAudio: (_) async {
          fail('Cancelled request delivered audio');
        },
      );
      final failure = expectLater(conversion, throwsStateError);
      await waiting.future;
      await converter.cancelStreamingChapter('/request-unique');
      handshake.complete(true);
      await failure;
      expect(conversions, 0);
      await events.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );
  test('a second stream for the same output is refused like on desktop and leaves the first untouched', () async {
    const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
    final events = StreamController<dynamic>.broadcast();
    final handshake = Completer<bool>();
    final waiting = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') return {'engineReady': true};
      if (call.method == 'cancelConversion') return null;
      if (call.method == 'streamReady') {
        if (!waiting.isCompleted) waiting.complete();
        return handshake.future;
      }
      return null;
    });
    final converter = AndroidEmbeddedConverter(channel: channel, chunkEvents: events.stream);
    final first = converter.streamChapter(
      inputPath: '/book.epub', outputPath: '/same-output', chapterIndex: 1, onFirstAudio: (_) async {},
    );
    final firstFailure = expectLater(first, throwsStateError);
    await waiting.future;
    await expectLater(
      converter.streamChapter(
        inputPath: '/book.epub', outputPath: '/same-output', chapterIndex: 2, onFirstAudio: (_) async {},
      ),
      throwsA(isA<EmbeddedConversionFailure>().having((e) => e.code, 'code', 'CONVERSION_BUSY')),
    );
    // The refused call must not have dropped the first stream's registration: cancelling still reaches it.
    await converter.cancelStreamingChapter('/same-output');
    handshake.complete(true);
    await firstFailure;
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
  test('a mid-chapter start reaches the native bridge as a source text offset', () async {
    const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
    final events = StreamController<dynamic>.broadcast();
    Map<Object?, Object?>? sent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') return {'engineReady': true};
      if (call.method == 'streamReady') return true;
      if (call.method == 'convert') sent = call.arguments as Map<Object?, Object?>;
      return null;
    });
    final converter = AndroidEmbeddedConverter(channel: channel, chunkEvents: events.stream);
    expect(converter, isA<PositionedChapterConverter>());
    await expectLater(
      converter.convertPositionedChapter(
        inputPath: '/book.epub',
        outputPath: '/request-offset',
        chapterIndex: 4,
        textOffset: 120,
        onFirstAudio: (_) async {},
      ),
      throwsA(isA<EmbeddedConversionFailure>()),
    );
    expect(sent?['textOffset'], 120);
    expect(sent?['chapterStart'], 4);
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
  test(
    'request-scoped chunk reaches reader before final chapter result',
    () async {
      const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
      final root = await Directory.systemTemp.createTemp('android-stream-');
      final chunk = File('${root.path}/0.mp3')..writeAsBytesSync([1, 2, 3]);
      final events = StreamController<dynamic>.broadcast(sync: true);
      final result = Completer<String>();
      final started = Completer<void>();
      final firstAudio = Completer<void>();
      final converter = AndroidEmbeddedConverter(
        channel: channel,
        chunkEvents: events.stream,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'status') return {'engineReady': true};
            if (call.method == 'streamReady') return true;
            expect(call.method, 'convert');
            expect((call.arguments as Map)['streaming'], true);
            started.complete();
            return result.future;
          });
      var completed = false;
      GrowingChapterAudioSource? live;
      final conversion = converter
          .streamChapter(
            inputPath: '/book.epub',
            outputPath: root.path,
            chapterIndex: 4,
            onFirstAudio: (source) async {
              live = source;
              final response = await source.request();
              expect(await response.stream.first, [1, 2, 3]);
              expect(source.isComplete, false);
              firstAudio.complete();
            },
          )
          .then((value) {
            completed = true;
            return value;
          });
      await started.future;
      events.add({
        'requestId': 'stale',
        'chapterIndex': 4,
        'chunkIndex': 0,
        'path': chunk.path,
      });
      events.add({
        'requestId': root.path,
        'chapterIndex': 5,
        'chunkIndex': 0,
        'path': chunk.path,
      });
      events.add({
        'requestId': root.path,
        'chapterIndex': 4,
        'chunkIndex': 0,
        'path': chunk.path,
      });
      await firstAudio.future;
      expect(completed, false);
      events.add({
        'requestId': root.path,
        'chapterIndex': 4,
        'chunkIndex': 0,
        'path': chunk.path,
      });
      result.complete(
        jsonEncode({
          'audioPath': chunk.path,
          'manifest': {
            'chapters': [
              {'sourceIndex': 4, 'title': 'Chapter4'},
            ],
          },
        }),
      );
      final converted = await conversion;
      expect(converted.chapterIndex, 4);
      // Same finalization as desktop: the live source learns the finished file.
      expect(live!.completedPath, converted.path);
      expect(converted.path, isNotEmpty);
      events.add({
        'requestId': root.path,
        'chapterIndex': 4,
        'chunkIndex': 1,
        'path': '/late.mp3',
      });
      await events.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await root.delete(recursive: true);
    },
  );
}
