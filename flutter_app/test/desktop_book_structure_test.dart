import 'dart:io';

import 'package:flutter_app/services/conversion/desktop_embedded_converter.dart';
import 'package:flutter_app/services/conversion/embedded_converter.dart';
import 'package:flutter_test/flutter_test.dart';

// Stands in for converter-ffi: the session handle is the opened path, and the structure call
// answers for it the way Rust does, without any chapter text.
const _fixture = r'''
#include <stdlib.h>
#include <string.h>
void* converter_session_open_per_file_v1(const char* path) {
 if (strcmp(path, "/missing.epub") == 0) return 0;
 return strdup(path);
}
void* converter_session_open(const char* path) { return strdup(path); }
void converter_session_free(void* session) { free(session); }
char* converter_session_metadata_json(void* session) { return 0; }
char* converter_session_structure_json(void* session) {
 if (strcmp((const char*)session, "/null-structure.epub") == 0) return 0;
 return strdup("{\"title\":\"Fixture\",\"chapters\":[{\"index\":\"0\",\"name\":\"One\",\"sourcePath\":\"one.xhtml\",\"level\":1,\"textChars\":12345}]}");
}
void converter_string_free(char* value) { free(value); }
char* converter_last_error(void) { return strdup("fixture failure"); }
''';

void main() {
  if (!Platform.isMacOS && !Platform.isLinux) return;
  late Directory directory;
  late String library;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'desktop-book-structure-',
    );
    final source = File('${directory.path}/fixture.c');
    await source.writeAsString(_fixture);
    library = '${directory.path}/fixture.${Platform.isMacOS ? 'dylib' : 'so'}';
    final result = await Process.run('cc', [
      '-std=c11',
      '-D_DEFAULT_SOURCE',
      '-shared',
      '-fPIC',
      source.path,
      '-o',
      library,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });
  tearDownAll(() async => directory.delete(recursive: true));

  test('structure lists chapter identity and length from Rust', () async {
    final structure = await desktopBookStructure(
      '/book.epub',
      libraryPath: library,
    );
    expect(structure['title'], 'Fixture');
    final chapters = structure['chapters'] as List;
    expect(chapters, hasLength(1));
    expect(chapters.single, {
      'index': '0',
      'name': 'One',
      'sourcePath': 'one.xhtml',
      'level': 1,
      'textChars': 12345,
    });
  });

  test('an unopenable book reports the Rust open error', () async {
    await expectLater(
      desktopBookStructure('/missing.epub', libraryPath: library),
      throwsA(
        isA<EmbeddedConversionFailure>()
            .having((error) => error.code, 'code', 'RUST_OPEN_FAILED')
            .having((error) => error.message, 'message', 'fixture failure'),
      ),
    );
  });

  test('a failed structure call reports the Rust error', () async {
    await expectLater(
      desktopBookStructure('/null-structure.epub', libraryPath: library),
      throwsA(
        isA<EmbeddedConversionFailure>()
            .having((error) => error.code, 'code', 'RUST_FAILED')
            .having((error) => error.message, 'message', 'fixture failure'),
      ),
    );
  });
}
