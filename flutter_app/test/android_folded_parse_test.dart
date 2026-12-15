import 'package:flutter/services.dart';
import 'package:flutter_app/features/conversion/android_converter_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the folded parse of the layout switch works without a job id', () async {
    // The native parse names no job; opening an unmigrated book needs both parses.
    const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'parse'
          ? '{"chapters":[{"index":0,"text":"um"}]}'
          : <String, Object>{'engineReady': true},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final book = await AndroidEmbeddedConverter(
      channel: channel,
    ).parseFolded(inputPath: '/tmp/missing.txt');
    expect(book.chapters.single.text, 'um');
  });

  test('the folded parse reads structure only: no OCR preparation', () async {
    // Same as desktop: OCR belongs to the per-file open, not to the layout switch.
    const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'parse'
          ? '{"chapters":[{"index":0,"text":"um"}]}'
          : <String, Object>{'engineReady': true};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AndroidEmbeddedConverter(
      channel: channel,
    ).parseFolded(inputPath: '/tmp/missing.pdf');
    expect(calls.toSet(), {'status', 'parse'});
  });
}
