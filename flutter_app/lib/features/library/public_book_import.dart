import 'dart:io';

import '../../models/book_entity.dart';
import '../../services/storage/library_store.dart';
import 'public_book_download.dart';

/// Imports a downloaded public book; the staging [download] is consumed either way.
Future<BookEntity> importDownloadedPublicBook({
  required LibraryStore store,
  required File download,
  required String displayFilename,
  required PublicBookCancellation cancellation,
}) async {
  try {
    cancellation.throwIfCancelled();
    final id = await LibraryStore.contentHash(download.path);
    cancellation.throwIfCancelled();
    final existing = store.books.where((book) => book.id == id).firstOrNull;
    if (existing != null && await File(existing.filePath).exists()) {
      if (existing.filePath != download.path) await download.delete();
      return existing;
    }
    final imported = await store.importBook(
      download.path,
      displayFilename: displayFilename,
    );
    if (cancellation.isCancelled) {
      // Cancelled while importing: undo a book this download added.
      if (existing == null) store.remove(imported.id);
      throw const PublicBookCancelled();
    }
    return imported;
  } on Exception {
    if (await download.exists()) await download.delete();
    rethrow;
  }
}
