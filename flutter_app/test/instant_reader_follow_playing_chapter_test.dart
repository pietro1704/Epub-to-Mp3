// A8, 2026-11-30: the player started chapter 3 while the EPUB reader stayed on chapter 1.
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/features/reader/reader_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_converter_core_json.dart';
import 'support/fake_audio_player_service.dart';

Future<FakeAudioPlayerService> _openReader(
  WidgetTester tester, {
  bool follow = true,
  String playingBook = 'book',
}) async {
  SharedPreferences.setMockInitialValues({'readerAutoScroll': follow});
  final prefs = await SharedPreferences.getInstance();
  final player = FakeAudioPlayerService()..currentBookId = playingBook;
  final fulltext = EbookFulltext.fromJson({
    'jobId': 'book',
    'bookTitle': 'Synthetic',
    'chapters': [
      for (var i = 0; i < 3; i++)
        {'index': i, 'name': 'Chapter $i', 'text': 'Text of chapter $i. ' * 20},
    ],
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: InstantReaderView(
          fulltext: fulltext,
          bookId: 'book',
          player: player,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

int _shownChapter(WidgetTester tester) =>
    tester.widget<ReaderView>(find.byType(ReaderView)).chapter.index;

Future<void> _playChapter(
  WidgetTester tester,
  FakeAudioPlayerService player,
  int chapter,
) async {
  await player.setQueue([ChapterProgress(index: chapter, status: 'running')]);
  await player.play();
  await tester.pumpAndSettle();
}

void main() {
  setUp(FakeConverterCoreJson.install);
  testWidgets('a reader that left the playing chapter stays until asked back', (
    tester,
  ) async {
    final player = await _openReader(tester);
    await _playChapter(tester, player, 1);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(InstantReaderView)),
    );
    expect(container.read(readerLeftPlayingChapterProvider), isFalse);

    tester.widget<ReaderView>(find.byType(ReaderView)).onPreviousChapter!();
    await tester.pumpAndSettle();
    await player.seek(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(container.read(readerLeftPlayingChapterProvider), isTrue);

    await _playChapter(tester, player, 2);
    expect(_shownChapter(tester), 0);

    container.read(readerPairRequestProvider.notifier).state++;
    await tester.pumpAndSettle();
    expect(_shownChapter(tester), 2);
    expect(container.read(readerLeftPlayingChapterProvider), isFalse);

    await _playChapter(tester, player, 1);
    expect(_shownChapter(tester), 1);
  });

  testWidgets('the reader follows the chapter that starts playing', (
    tester,
  ) async {
    final player = await _openReader(tester);
    expect(_shownChapter(tester), 0);

    await _playChapter(tester, player, 2);

    expect(_shownChapter(tester), 2);
  });

  testWidgets('with follow audio off the page does not move', (tester) async {
    final player = await _openReader(tester, follow: false);

    await _playChapter(tester, player, 2);

    expect(_shownChapter(tester), 0);
  });

  testWidgets('audio of another book does not move the page', (tester) async {
    final player = await _openReader(tester, playingBook: 'other');

    await _playChapter(tester, player, 2);

    expect(_shownChapter(tester), 0);
  });

  testWidgets('pause and resume keep the chapter the user browsed to', (
    tester,
  ) async {
    final player = await _openReader(tester);
    await _playChapter(tester, player, 2);
    final reader = tester.state(find.byType(InstantReaderView)) as dynamic;
    expect(reader.returnToPreviousChapter(), isTrue);
    await tester.pumpAndSettle();

    await player.pause();
    await player.play();
    await tester.pumpAndSettle();

    expect(_shownChapter(tester), 1);
  });
}
