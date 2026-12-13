import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml')
      .readAsStringSync();

  test('manifest enables Auto Backup through explicit rules', () {
    expect(manifest, contains('android:allowBackup="true"'));
    expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );
  });

  for (final name in ['backup_rules', 'data_extraction_rules']) {
    test('$name backs up only the library archive, never audio or models', () {
      final xml = File('android/app/src/main/res/xml/$name.xml')
          .readAsStringSync();
      final includes = RegExp(r'<include\b[^>]*>').allMatches(xml).toList();
      expect(includes, isNotEmpty, reason: 'an allowlist limits the backup');
      for (final include in includes) {
        expect(include.group(0), contains('domain="file"'));
        expect(include.group(0), contains('path="auto-backup/"'));
      }
      expect(xml, isNot(contains('tts-models')));
      expect(xml, isNot(contains('domain="sharedpref"')));
      expect(xml, isNot(contains('domain="root"')));
    });
  }

  test('device transfer follows the same allowlist, cloud backup too', () {
    final xml = File('android/app/src/main/res/xml/data_extraction_rules.xml')
        .readAsStringSync();
    expect(xml, contains('<cloud-backup'));
    expect(xml, contains('<device-transfer'));
  });
}
