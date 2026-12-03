part of 'desktop_embedded_converter.dart';

/// The chapter list of the book at [path] without chapter text, as Rust's
/// `converter_session_structure_json` returns it: `{"title", "chapters": [{"index",
/// "name", "sourcePath", "level", "textChars"}]}`. Its size follows the chapter count, so a
/// caller that only lists or counts chapters does not copy the book's text across the FFI.
/// Chapters are listed one per EPUB file, like the reader's parse.
Future<Map<String, dynamic>> desktopBookStructure(
  String path, {
  String? libraryPath,
}) {
  final library = libraryPath ?? DesktopEmbeddedConverter._resolveLibraryPath();
  return Isolate.run(
    () => DesktopEmbeddedConverter(libraryPath: library)._structureSync(path),
  );
}

extension on DesktopEmbeddedConverter {
  Map<String, dynamic> _structureSync(String path) {
    // Looked up on use: libraries built before this export still open for everything else.
    final structure = _library.lookupFunction<_MetadataNative, _MetadataDart>(
      'converter_session_structure_json',
    );
    return _withSession(
      path,
      (session) =>
          jsonDecode(_readString(structure(session))) as Map<String, dynamic>,
    );
  }
}
