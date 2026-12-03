import 'package:flutter/foundation.dart';

/// Short legal line shown on the Flutter licenses page.
const String appLegalese =
    'EpubToMp3 source code is MIT licensed. Binaries that bundle eSpeak NG '
    'are distributed under GPL-3.0-or-later. Source: '
    'https://github.com/pietro1704/Epub-to-Mp3';

/// Licenses of bundled native components that Flutter's pub-package scan
/// cannot see. Dart and Flutter packages are registered by the framework.
const List<ThirdPartyLicense> bundledNativeLicenses = <ThirdPartyLicense>[
  ThirdPartyLicense(
    packages: <String>['eSpeak NG'],
    text:
        'eSpeak NG is licensed under the GNU General Public License, version 3 '
        'or (at your option) any later version. Corresponding source: '
        'https://github.com/espeak-ng/espeak-ng and '
        'https://github.com/pietro1704/Epub-to-Mp3 (native/vendor).',
  ),
  ThirdPartyLicense(
    packages: <String>['libmpv', 'FFmpeg'],
    text:
        'libmpv is built as LGPL-2.1-or-later (-Dgpl=false) and FFmpeg as '
        'LGPL-3.0-or-later (--disable-gpl --enable-version3). Build recipes '
        'and source: https://github.com/pietro1704/Epub-to-Mp3 '
        '(native/THIRD_PARTY_NOTICES.md).',
  ),
];

class ThirdPartyLicense {
  const ThirdPartyLicense({required this.packages, required this.text});
  final List<String> packages;
  final String text;
}

bool _registered = false;

/// Adds the bundled native component licenses to Flutter's license registry
/// so `showLicensePage` lists them with the pub packages.
void registerBundledNativeLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final entry in bundledNativeLicenses) {
      yield LicenseEntryWithLineBreaks(entry.packages, entry.text);
    }
  });
}
