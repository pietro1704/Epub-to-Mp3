import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// converter-ffi keeps its last error per thread, so it must be read on the
// worker that made the failing call, not in the UI thread reply.
void main() {
  test('Android replies never read the native error on the UI thread', () {
    final sources = Directory(
      'android/app/src/main/kotlin/com/pietrocode/epubtomp3/flutter_app',
    ).listSync().whereType<File>().where((file) => file.path.endsWith('.kt'));

    final offenders = [
      for (final file in sources)
        for (final line in file.readAsLinesSync())
          if (line.contains('result.error(') &&
              line.contains('nativeLastError()'))
            '${file.uri.pathSegments.last}: ${line.trim()}',
    ];

    expect(offenders, isEmpty);
  });
}
