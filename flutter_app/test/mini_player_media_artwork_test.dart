import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/now_playing_artwork.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/playback/mini_player_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

const _cover =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

BookEntity _book(String id, {String? cover}) => BookEntity(
  id: id,
  title: 'Fixture book $id',
  filePath: '/tmp/$id.epub',
  displayFilename: '$id.epub',
  addedAt: DateTime(2025),
  coverBase64: cover,
);

void main() {
  test(
    'artwork is written as complete, reusable files based on content',
    () async {
      final cache = await Directory.systemTemp.createTemp('now-playing-test-');
      addTearDown(() => cache.delete(recursive: true));
      final first = Uint8List.fromList([1, 2, 3]);
      final second = Uint8List.fromList([4, 5, 6]);
      final results = await Future.wait([
        cacheNowPlayingArtwork(cache, first),
        cacheNowPlayingArtwork(cache, first),
        cacheNowPlayingArtwork(cache, second),
      ]);
      expect(results.first.scheme, 'file');
      expect(results[0], results[1]);
      expect(results[2], isNot(results[0]));
      expect(await File.fromUri(results[0]).readAsBytes(), first);
      expect(await File.fromUri(results[2]).readAsBytes(), second);
      expect(await cache.list().length, 2);
    },
  );
  testWidgets('Now Playing publishes and clears the active book artwork', (
    tester,
  ) async {
    final first = _book('first', cover: _cover);
    final second = _book('second');
    SharedPreferences.setMockInitialValues({
      'library.books.v1': '[${first.encode()},${second.encode()}]',
    });
    final prefs = await SharedPreferences.getInstance();
    final player = FakeAudioPlayerService()..currentBookId = first.id;
    await player.setQueue([const ChapterProgress(index: 0, name: 'Start')]);
    final handler = BackgroundAudioHandler(player);
    addTearDown(handler.dispose);
    final artworkUri = Uri.file('/tmp/current-book-cover');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          globalAudioPlayerProvider.overrideWithValue(player),
          backgroundAudioHandlerProvider.overrideWithValue(handler),
          nowPlayingArtworkProvider.overrideWith(
            (ref, cover) async => artworkUri,
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: MiniPlayerBar())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(handler.mediaItem.value?.id, 'first:chapter-0');
    expect(handler.mediaItem.value?.artUri, artworkUri);

    player.currentBookId = second.id;
    await player.setQueue([const ChapterProgress(index: 1, name: 'Next')]);
    await tester.pumpAndSettle();
    expect(handler.mediaItem.value?.id, 'second:chapter-1');
    expect(handler.mediaItem.value?.artUri, isNull);
  });
}
