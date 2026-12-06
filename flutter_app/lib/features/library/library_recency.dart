import '../../models/book_entity.dart';
import '../../services/conversion/converter_core_json.dart';

/// The library's "Recently read or played" order and each book's read date, as converter-core
/// decides them (`converter_library_recent_order_json_v1`). Flutter keeps no copy of the rule:
/// without the converter library the books keep the given order and none has a read date.
class LibraryRecency {
  const LibraryRecency._(this._ids, this._lastReadAt);

  final List<String> _ids;
  final Map<String, DateTime> _lastReadAt;

  factory LibraryRecency.of(List<BookEntity> books, {ConverterCoreJson? core}) {
    final converter =
        core ?? (ConverterCoreJson.available ? ConverterCoreJson.shared : null);
    if (converter == null) {
      return LibraryRecency._([for (final book in books) book.id], const {});
    }
    final reply = converter.libraryRecentOrder({
      'books': [for (final book in books) _entry(book)],
    });
    final lastReadAt = (reply['lastReadAt'] as Map?) ?? const {};
    return LibraryRecency._((reply['ids'] as List).cast<String>(), {
      for (final MapEntry(:key, :value) in lastReadAt.entries)
        key as String: DateTime.fromMillisecondsSinceEpoch(
          (value as num).toInt(),
        ),
    });
  }

  static Map<String, Object> _entry(BookEntity book) => {
    'id': book.id,
    'addedAt': book.addedAt.millisecondsSinceEpoch,
    if (book.lastOpenedAt case final opened?)
      'lastOpenedAt': opened.millisecondsSinceEpoch,
    if (book.lastPlayedAt case final played?)
      'lastPlayedAt': played.millisecondsSinceEpoch,
  };

  /// [books] most recent first.
  List<BookEntity> order(List<BookEntity> books) {
    final byId = {for (final book in books) book.id: book};
    return [for (final id in _ids) ?byId[id]];
  }

  /// When the book was last opened or played; null when it never was, even if added again.
  DateTime? lastReadAt(String bookId) => _lastReadAt[bookId];
}
