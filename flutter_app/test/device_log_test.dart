import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/services/device_log.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'events reach the core log only after start, lifecycle included',
    () async {
      final fake = FakeConverterCoreJson();
      ConverterCoreJson.shared = fake;
      final log = DeviceLog.instance..resetForTest();

      DeviceLog.log('reader', 'page_turn', {'page': 1});
      expect(fake.deviceLogEvents, isEmpty);

      await log.start(directory: Directory.systemTemp);
      DeviceLog.log('reader', 'page_turn', {'page': 2});
      log.didChangeAppLifecycleState(AppLifecycleState.paused);

      expect(fake.deviceLogDirectory, Directory.systemTemp.path);
      expect(fake.deviceLogEvents.map((e) => '${e.$1}/${e.$2}').toList(), [
        'app/launch',
        'reader/page_turn',
        'app/lifecycle',
      ]);
      expect(fake.deviceLogEvents.last.$3, {'state': 'paused'});
      log.resetForTest();
    },
  );

  test('an older library without the log leaves the app untouched', () async {
    ConverterCoreJson.shared = _NoLog();
    final log = DeviceLog.instance..resetForTest();
    await log.start(directory: Directory.systemTemp);
    DeviceLog.log('reader', 'page_turn');
  });
}

class _NoLog extends FakeConverterCoreJson {
  @override
  bool deviceLogOpen(String directory, String client) => false;
}
