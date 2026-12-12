import 'package:flutter/services.dart';
import 'package:flutter_app/features/conversion/pdf_ocr_preparer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Android OCR stores the word positions after the page text', () async {
    const channel = MethodChannel('test/ocr');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'pdfImagePages':
              return '{"pages":[2]}';
            case 'pdfOcrPageWords':
              return {'text': 'Hello', 'words': '[{"start":0}]'};
            default:
              return '{}';
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final read = await PdfOcrPreparer.android(channel).prepare('/tmp/x.pdf');
    expect(read, 1);
    expect(calls, contains('pdfOcrPageSet'));
    expect(calls, contains('pdfOcrPageWordsSet'));
  });
}
