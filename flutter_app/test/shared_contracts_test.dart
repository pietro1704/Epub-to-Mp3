// The shared contract cases of converter-core, through the real converter-ffi.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final library = Platform.environment['TTS_TEST_FFI_LIBRARY'];

  test(
    'converter-ffi matches every contract case it binds',
    () {
      final core = ConverterCoreJson(DynamicLibrary.open(library!));
      final operations = {'pdfReadingMap': core.pdfReadingMap};
      var cases = 0;
      final files = Directory(
        '../crates/converter-core/tests/contracts',
      ).listSync().whereType<File>();
      for (final file in files.where((file) => file.path.endsWith('.json'))) {
        final contract = jsonDecode(file.readAsStringSync()) as Map;
        final run = operations[contract['operation']];
        if (run == null) continue;
        expect(
          run((contract['input'] as Map).cast<String, dynamic>()),
          contract['expected'],
          reason: file.path,
        );
        cases++;
      }
      expect(cases, greaterThan(0));
    },
    skip: library == null
        ? 'Provide an explicitly built converter-ffi library'
        : false,
  );
}
