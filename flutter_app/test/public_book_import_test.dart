import 'dart:io';

import 'package:flutter_app/features/library/public_book_download.dart';
import 'package:flutter_app/features/library/public_book_import.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cancelling while the book is being imported leaves nothing behind',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = LibraryStore(prefs: await SharedPreferences.getInstance());
      final dir = await Directory.systemTemp.createTemp('public_import_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/book.epub')
        ..writeAsBytesSync([1, 2, 3, 4, 5]);
      final cancellation = PublicBookCancellation();
      // The store notifies as importBook adds the book; cancel at that moment,
      // i.e. after the last checkpoint but before the import has returned.
      store.addListener(cancellation.cancel);

      await expectLater(
        importDownloadedPublicBook(
          store: store,
          download: file,
          displayFilename: 'Book.epub',
          cancellation: cancellation,
        ),
        throwsA(isA<PublicBookCancelled>()),
      );

      expect(store.books, isEmpty);
      expect(file.existsSync(), isFalse);
    },
  );
}
