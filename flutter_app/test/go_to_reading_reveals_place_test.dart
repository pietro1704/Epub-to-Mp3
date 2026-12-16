// "Go to reading" lowers the expanded player and shows the reader of the playing book
// already on the narrated place; the old page never shows.
import 'package:flutter/material.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/full_player_sheet.dart';
import 'package:flutter_app/features/reader/instant_reader_view.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';
import 'support/fake_converter_core_json.dart';

const _target = 'Frase alvo narrada agora.';
const _oldPage = 'Paragrafo numero 0 antes do alvo.';

final _html = [
  for (var i = 0; i < 40; i++) '<p>Paragrafo numero $i antes do alvo.</p>',
  '<p>$_target</p>',
  for (var i = 0; i < 40; i++) '<p>Paragrafo numero $i depois do alvo.</p>',
].join();
final _text = _html
    .replaceAll(RegExp(r'</p>'), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .trim();

EbookFulltext _book(String id) => EbookFulltext(
  jobId: id,
  chapters: [FulltextChapter(index: 0, text: _text, html: _html)],
);

Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({'readerLayout': 'paginated'});
  return SharedPreferences.getInstance();
}

Future<FakeAudioPlayerService> _narrating(String bookId) async {
  final player = FakeAudioPlayerService()..currentBookId = bookId;
  await player.setQueue([
    ChapterProgress(
      index: 0,
      status: 'done',
      textOffset: _text.indexOf(_target),
    ),
  ]);
  await player.play();
  await player.pause();
  return player;
}

/// A home page that opens the expanded player as a route over it.
Widget _app(
  SharedPreferences prefs, {
  required FakeAudioPlayerService player,
  required String? sheetBook,
  Widget? home,
}) {
  return ProviderScope(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              Expanded(child: home ?? const SizedBox()),
              TextButton(
                key: const ValueKey('open-player'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: FullPlayerSheet(
                        player: player,
                        bookTitle: 'T',
                        bookId: sheetBook,
                      ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Whether any text containing [text] sits inside the reader's visible page.
bool _shown(WidgetTester t, String text) {
  final viewport = find.byKey(const ValueKey('rich-reader-viewport'));
  if (viewport.evaluate().isEmpty) return false;
  final page = t.getRect(viewport);
  return find.textContaining(text, findRichText: true).evaluate().any((e) {
    final r = t.getRect(find.byElementPredicate((x) => x == e));
    return r.bottom > page.top && r.top < page.bottom;
  });
}

ProviderContainer _container(WidgetTester t) => ProviderScope.containerOf(
  t.element(find.byKey(const ValueKey('open-player'))),
);

void main() {
  setUp(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });
  tearDown(() => ConverterCoreJson.shared = null);

  testWidgets(
    'a sheet for another book still opens the reader of the playing book',
    (t) async {
      final player = await _narrating('book-2');
      await t.pumpWidget(
        _app(await _prefs(), player: player, sheetBook: 'book-1'),
      );
      await t.tap(find.byKey(const ValueKey('open-player')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('fullPlayer.cover')));
      await t.pumpAndSettle();

      expect(find.byType(FullPlayerSheet), findsNothing);
      final c = _container(t);
      expect(c.read(currentlyReadingBookIdProvider), 'book-2');
      expect(c.read(appDestinationProvider), AppDestination.reader);
    },
  );

  testWidgets(
    'without a playing chapter the tap still lowers the player and opens the book',
    (t) async {
      final player = FakeAudioPlayerService()..currentBookId = 'book-1';
      await t.pumpWidget(
        _app(await _prefs(), player: player, sheetBook: 'book-1'),
      );
      await t.tap(find.byKey(const ValueKey('open-player')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('fullPlayer.cover')));
      await t.pumpAndSettle();

      expect(find.byType(FullPlayerSheet), findsNothing);
      final c = _container(t);
      expect(c.read(currentlyReadingBookIdProvider), 'book-1');
      expect(c.read(appDestinationProvider), AppDestination.reader);
    },
  );

  testWidgets(
    'the reader is on the narrated place when the player starts to go down',
    (t) async {
      final player = await _narrating('book');
      await t.pumpWidget(
        _app(
          await _prefs(),
          player: player,
          sheetBook: 'book',
          home: InstantReaderView(
            fulltext: _book('book'),
            bookId: 'book',
            player: player,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('open-player')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('fullPlayer.cover')));
      await t.pump(); // first frame of the descent: the sheet is still there
      expect(find.byType(FullPlayerSheet), findsOneWidget);
      expect(_shown(t, _target), isTrue);
      expect(_shown(t, _oldPage), isFalse);
    },
  );

  testWidgets('a book that was still loading never shows the old page', (
    t,
  ) async {
    final player = await _narrating('book');
    final loaded = ValueNotifier(false);
    await t.pumpWidget(
      _app(
        await _prefs(),
        player: player,
        sheetBook: 'book',
        home: ValueListenableBuilder<bool>(
          valueListenable: loaded,
          builder: (_, done, _) => done
              ? InstantReaderView(
                  fulltext: _book('book'),
                  bookId: 'book',
                  player: player,
                )
              : const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
    await t.tap(find.byKey(const ValueKey('open-player')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('fullPlayer.cover')));
    await t.pump();

    loaded.value = true; // the book finishes loading after the tap
    for (var frame = 0; frame < 12; frame++) {
      await t.pump(const Duration(milliseconds: 50));
      expect(_shown(t, _oldPage), isFalse, reason: 'old page at frame $frame');
    }
    expect(_shown(t, _target), isTrue);
  });
}
