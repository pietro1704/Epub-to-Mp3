import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/features/library/cover_search.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers as Rust would: only the iTunes source finds a cover, Open Library is offline.
Future<String?> _fakeCall(String body) async {
  final request = jsonDecode(body) as Map<String, dynamic>;
  const apple = {
    'id': 'apple',
    'source': 'itunes',
    'title': 'Kenobi',
    'author': 'J',
    'thumbnail': 'https://a.mzstatic.com/s',
    'image': 'https://a.mzstatic.com/l',
  };
  final candidates = request['candidates'] as List?;
  return jsonEncode(switch (request['action']) {
    'plan' => {
      'query': 'Kenobi',
      'sources': ['book', 'itunes', 'openLibrary'],
    },
    'search' => {
      'candidates': request['source'] == 'itunes' ? [apple] : <Object>[],
      'error': request['source'] == 'openLibrary' ? 'offline' : null,
    },
    'rank' => {
      'candidates': candidates,
      'recommended': candidates!.isEmpty ? null : 'apple',
      'selected': request['picked'] ?? (candidates.isEmpty ? null : 'apple'),
    },
    _ => {
      'imageBase64': base64Encode([9, 9]),
    },
  });
}

BookEntity _book({String? cover}) => BookEntity(
  id: 'a',
  title: 'Kenobi_z_library',
  filePath: '/missing/kenobi.epub',
  displayFilename: 'kenobi.epub',
  addedAt: DateTime(2026),
  coverBase64: cover,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the recommended cover is selected and offline sources are reported', () async {
    final model = CoverChooserModel(book: _book(), call: _fakeCall);
    addTearDown(model.dispose);
    await model.start();

    expect(model.query, 'Kenobi');
    expect(model.selectedId, 'apple');
    expect(model.recommendedId, 'apple');
    expect(model.thumbnails['apple'], [9, 9]);
    expect(model.message, CoverMessage.offline);
    expect(await model.apply(), [9, 9]);
  });

  test('a source that did not answer is told apart from no covers', () async {
    final model = CoverChooserModel(
      book: _book(),
      call: (body) async {
        final request = jsonDecode(body) as Map<String, dynamic>;
        return jsonEncode(switch (request['action']) {
          'plan' => {
            'query': 'Kenobi',
            'sources': ['book', 'itunes', 'openLibrary'],
          },
          'search' => {
            'candidates': <Object>[],
            'error': request['source'] == 'openLibrary' ? 'limited' : null,
          },
          _ => {'candidates': <Object>[], 'recommended': null, 'selected': null},
        });
      },
    );
    addTearDown(model.dispose);
    await model.start();
    expect(model.message, CoverMessage.unavailable);
  });

  test('a failed plan searches nothing and shows the failure', () async {
    final actions = <Object?>[];
    final model = CoverChooserModel(
      book: _book(),
      call: (body) async {
        actions.add((jsonDecode(body) as Map)['action']);
        return null;
      },
    );
    addTearDown(model.dispose);
    await model.start();
    expect(actions, ['plan']);
    expect(model.message, CoverMessage.unavailable);
  });

  test('a chosen cover survives refresh, restart and re-import, and can be restored', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final root = await Directory.systemTemp.createTemp('change-cover-');
    addTearDown(() => root.delete(recursive: true));
    final covers = Directory('${root.path}/covers');
    final file = await File('${root.path}/b.epub').writeAsString('body');
    final store = LibraryStore(
      prefs: prefs,
      metadataReader: (_) async => const EpubMetadata(coverBase64: 'T0xE'),
      shelfReader: (paths) async => [
        for (final _ in paths) const EpubMetadata(coverBase64: 'TkVX'),
      ],
    )..useCoverDirectory(covers);
    addTearDown(store.dispose);
    final id = (await store.importBook(file.path)).id;

    store.setChosenCover(id, 'UElDSw==');
    await store.refreshShelf();
    await store.importBook(file.path);
    expect(store.books.single.displayCoverBase64, 'UElDSw==');
    expect(store.books.single.coverBase64, 'TkVX');
    expect(prefs.getString('library.books.v1'), isNot(contains('UElDSw')));

    final reopened = LibraryStore(prefs: prefs)..useCoverDirectory(covers);
    addTearDown(reopened.dispose);
    expect(reopened.books.single.displayCoverBase64, 'UElDSw==');

    reopened.setChosenCover(id, null);
    expect(reopened.books.single.displayCoverBase64, 'TkVX');
    expect(File('${covers.path}/$id.chosen-cover').existsSync(), isFalse);
  });

  testWidgets('a secondary click opens the book actions', (tester) async {
    const pixel =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 180,
            height: 360,
            child: LibraryBookTile(
              book: _book(cover: pixel),
              onTap: () {},
              onLongPress: () => opened++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(InkWell), buttons: kSecondaryButton);
    expect(opened, 1);
  });
}
