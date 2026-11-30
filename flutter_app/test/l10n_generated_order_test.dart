import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the committed localizations are what gen-l10n writes', () {
    // A stale order is rewritten by every build, which then has tracked changes.
    final arb = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map;
    final declared = RegExp(r'^  String (?:get )?(\w+)(?:\(|;)', multiLine: true)
        .allMatches(File('lib/l10n/app_localizations.dart').readAsStringSync())
        .map((match) => match[1]);
    expect(declared, arb.keys.where((key) => !(key as String).startsWith('@')));
  });
}
