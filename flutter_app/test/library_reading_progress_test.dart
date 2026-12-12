import 'dart:io';

import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/library/storage/local_fulltext_cache.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  test(
    'library facts refresh the saved text position for the correct chapter',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'library-progress-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final cache = LocalFulltextCache(
        directoryProvider: () async => directory,
      );
      final book = BookEntity(
        id: 'reading',
        title: 'Reading',
        filePath: '/book.epub',
        displayFilename: 'book.epub',
        addedAt: DateTime(2026, 12, 1),
      );
      await cache.save(
        const EbookFulltext(
          jobId: 'reading',
          chapters: [
            FulltextChapter(index: 1, text: 'First'),
            FulltextChapter(index: 2, text: '😀abcdefghi'),
          ],
        ),
        book.id,
      );
      SharedPreferences.setMockInitialValues({
        'readPos_ch_reading': 1,
        'readPos_sourceChapter_reading': 1,
        'readPos_offset_reading': 5,
        'resume:book:reading:chapter': 0,
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          localFulltextCacheProvider.overrideWithValue(cache),
        ],
      );
      addTearDown(container.dispose);
      final facts = libraryBookFactsProvider(book);
      expect((await container.read(facts.future)).progressPercent, 75);

      container.read(appDestinationProvider.notifier).state =
          AppDestination.reader;
      await prefs.setInt('readPos_ch_reading', 0);
      container.read(appDestinationProvider.notifier).state =
          AppDestination.library;
      expect((await container.read(facts.future)).progressPercent, 0);
    },
  );
}
