import 'package:flutter_app/features/playback/background_audio_handler.dart';
import 'package:flutter_app/features/playback/now_playing_leaf.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

EbookFulltext _book() => const EbookFulltext(
  jobId: 'j',
  chapters: [
    FulltextChapter(
      index: 1,
      name: 'Part I',
      text: 'x',
      anchors: {'a': 100, 'b': 600},
    ),
  ],
  toc: [
    FulltextTocEntry(
      title: 'Part I',
      chapterIndex: 1,
      children: [
        FulltextTocEntry(title: 'A', chapterIndex: 1, fragment: 'a'),
        FulltextTocEntry(title: 'B', chapterIndex: 1, fragment: 'b'),
      ],
    ),
  ],
);

void main() {
  test(
    'the media item shows the narrated nested entry with its own times',
    () async {
      final core = FakeConverterCoreJson()
        ..nowPlayingLeafReply = (_) => {
          'title': 'B',
          'number': '1.2',
          'startSeconds': 60.0,
          'endSeconds': 100.0,
          'durationSeconds': 40.0,
          'elapsedSeconds': 10.0,
        };
      final player = FakeAudioPlayerService()..currentBookId = 'book-1';
      await player.setQueue([
        const ChapterProgress(
          index: 0,
          name: 'Part I',
          status: 'completed',
          downloadUrl: 'file:///a.mp3',
          chars: 1500,
          durationSeconds: 100,
        ),
      ]);
      await player.seek(const Duration(seconds: 70));
      final handler = BackgroundAudioHandler(
        player,
        leafResolver: NowPlayingLeafResolver(
          core: core,
          loadFulltext: (_) async => _book(),
        ),
      );
      addTearDown(handler.dispose);

      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'The Book',
          chapterTitle: 'Part I',
          chapterIndex: 0,
        ),
      );

      expect(handler.mediaItem.value?.title, 'B');
      expect(handler.mediaItem.value?.duration, const Duration(seconds: 40));
      expect(
        handler.playbackState.value.updatePosition,
        const Duration(seconds: 10),
      );
      // The scrubber spans the entry, so seeking adds the entry's start.
      await handler.seek(const Duration(seconds: 5));
      expect(player.positionSeconds, 65);
    },
  );

  test(
    'without a contents list the chapter keeps its own title and times',
    () async {
      final core = FakeConverterCoreJson();
      final player = FakeAudioPlayerService()..currentBookId = 'book-1';
      await player.setQueue([
        const ChapterProgress(
          index: 0,
          name: 'One',
          status: 'completed',
          chars: 1500,
          durationSeconds: 100,
        ),
      ]);
      final handler = BackgroundAudioHandler(
        player,
        leafResolver: NowPlayingLeafResolver(
          core: core,
          loadFulltext: (_) async => null,
        ),
      );
      addTearDown(handler.dispose);
      await handler.setMetadata(
        const BackgroundAudioMetadata(
          bookId: 'book-1',
          bookTitle: 'The Book',
          chapterTitle: 'One',
          chapterIndex: 0,
        ),
      );
      expect(handler.mediaItem.value?.title, 'One');
      expect(handler.mediaItem.value?.duration, const Duration(seconds: 100));
    },
  );
}
