import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_converter_core_json.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(FakeConverterCoreJson.install);
  const converterChannel = MethodChannel(AndroidEmbeddedConverter.channelName);
  const pathsChannel = MethodChannel('plugins.flutter.io/path_provider');
  const noticesChannel = MethodChannel('epub_to_mp3/platform_voice');
  late Directory documents;
  late List<MethodCall> converterCalls;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('manual-range-test-');
    converterCalls = [];
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathsChannel,
      (_) async => documents.path,
    );
    messenger.setMockMethodCallHandler(noticesChannel, (_) async => null);
    messenger.setMockMethodCallHandler(converterChannel, (call) async {
      converterCalls.add(call);
      if (call.method == 'ttsModels') return null;
      if (call.method == 'status') {
        return {'runtimeLoaded': true, 'engineReady': true};
      }
      if (call.method == 'convert') {
        return '{"jobId":"range-result","chapters":[{"sourceIndex":5}]}';
      }
      throw StateError('Unexpected converter call: ${call.method}');
    });
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [converterChannel, pathsChannel, noticesChannel]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    await documents.delete(recursive: true);
  });

  Future<void> submitRange(
    WidgetTester tester,
    String start,
    String end,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          embeddedConverterProvider.overrideWithValue(
            AndroidEmbeddedConverter(channel: converterChannel),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ConvertScreen(initialFilePath: '/owned/book.epub'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Chapter range (e.g. 3-7) — optional'),
      end.isEmpty ? start : '$start-$end',
    );
    await tester.scrollUntilVisible(
      find.text('Start conversion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Start conversion'));
    await tester.pumpAndSettle();
  }

  testWidgets('invalid chapter text never starts the Android converter', (
    tester,
  ) async {
    await submitRange(tester, 'NaN', '6');
    expect(converterCalls, isEmpty);
    expect(find.text('range-result'), findsNothing);
    expect(find.textContaining('positive integers starting at 1'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final (description, start, end, message) in [
    ('zero-based From', '0', '1', 'starting at 1'),
    ('zero-based single', '0', '', 'starting at 1'),
    ('negative From', '-1', '6', 'invalid'),
    ('negative To', '5', '-1', 'invalid'),
    ('invalid To', '5', 'NaN', 'positive integers starting at 1'),
    ('fractional From without chapter list', '1.5', '6', 'positive integers starting at 1'),
    ('nondecimal From', '0x5', '6', 'positive integers starting at 1'),
    ('overflow From', '2147483648', '', 'positive integers starting at 1'),
    ('overflow To', '5', '2147483648', 'positive integers starting at 1'),
    ('inverted range', '6', '5', 'greater than or equal to From'),
    ('To without From', '', '6', 'Enter From when specifying To'),
  ]) {
    testWidgets('$description is rejected before any native call', (
      tester,
    ) async {
      await submitRange(tester, start, end);
      expect(converterCalls, isEmpty);
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('range-result'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final (description, start, end, expectedStart, expectedEnd) in [
    ('first chapter 1-based', '1', '2', 0, 1),
    ('literal selected range (1-based to 0-based)', '5', '6', 4, 5),
    ('single chapter', '5', '5', 4, 4),
    ('empty range', '', '', -1, -1),
    ('From without To selects one chapter', '5', '', 4, 4),
    (
      'native integer boundary',
      '2147483647',
      '2147483647',
      2147483646,
      2147483646,
    ),
  ]) {
    testWidgets('$description reaches the Android adapter unchanged', (
      tester,
    ) async {
      await submitRange(tester, start, end);
      expect(converterCalls.map((call) => call.method), ['status', 'convert']);
      final arguments = converterCalls.last.arguments as Map;
      expect(arguments['inputPath'], '/owned/book.epub');
      expect(arguments['chapterStart'], expectedStart);
      expect(arguments['chapterEnd'], expectedEnd);
      expect(find.text('Retry'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
