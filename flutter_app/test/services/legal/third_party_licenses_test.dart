import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/services/legal/third_party_licenses.dart';

void main() {
  test('registers eSpeak NG and libmpv notices in the license registry', () async {
    registerBundledNativeLicenses();
    final packages = <String>{};
    await for (final entry in LicenseRegistry.licenses) {
      packages.addAll(entry.packages);
    }
    expect(packages, containsAll(<String>['eSpeak NG', 'libmpv', 'FFmpeg']));
  });
}
