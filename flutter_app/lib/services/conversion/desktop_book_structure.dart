import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'converter_core_json.dart';
import 'desktop_session_reader.dart';

/// The chapter list of the book at [path] without chapter text, as Rust's
/// `converter_session_structure_json` returns it: `{"title", "chapters": [{"index",
/// "name", "sourcePath", "level", "textChars"}]}`. Its size follows the chapter count, so a
/// caller that only lists or counts chapters does not copy the book's text across the FFI.
/// Chapters are listed one per EPUB file, like the reader's parse.
Future<Map<String, dynamic>> desktopBookStructure(
  String path, {
  String? libraryPath,
}) {
  final library = libraryPath ?? converterLibraryPath();
  return Isolate.run(
    () =>
        DesktopSessionReader(ffi.DynamicLibrary.open(library))
            .structureSync(path),
  );
}
