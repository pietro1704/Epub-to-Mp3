import 'package:flutter/widgets.dart';
import 'package:flutter_app/features/reader/keep_screen_on.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(FakeConverterCoreJson.install);

  test('the setting is off before the user chooses', () {
    expect(KeepScreenOnRule.defaultEnabled(), isFalse);
  });

  test('the lock is held only with the setting on, in the foreground, until the reader closes', () {
    var enabled = false;
    final calls = <bool>[];
    final hold = KeepScreenOnHold(
      isEnabled: () => enabled,
      setLock: (value) async => calls.add(value),
    );
    expect(calls, [false], reason: 'off by default holds nothing');

    enabled = true;
    hold.refresh();
    expect(calls.last, isTrue);

    hold.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(calls.last, isFalse, reason: 'background releases the lock');
    hold.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(calls.last, isTrue);

    final before = calls.length;
    hold.refresh();
    expect(calls.length, before, reason: 'no repeat call when nothing changed');

    hold.dispose();
    expect(calls.last, isFalse, reason: 'leaving the reader releases the lock');
  });
}
