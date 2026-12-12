// iPhone 16e, 2026-12-01: after "Play from here" the highlight did not follow on the visible page.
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

import 'support/fake_audio_player_service.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'support/fake_converter_core_json.dart';

final _text = [for (var i = 0; i < 20; i++) 'Sentence number $i is here. '].join();

Future<FakeAudioPlayerService> _openReader(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final player = FakeAudioPlayerService()..currentBookId = 'book';
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: InstantReaderView(
          fulltext: EbookFulltext.fromJson({
            'jobId': 'book',
            'bookTitle': 'Synthetic',
            'chapters': [
              {'index': 0, 'name': 'Chapter', 'text': _text},
            ],
          }),
          bookId: 'book',
          player: player,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

/// The text of the highlighted sentence on the reader.
String? _highlighted(WidgetTester tester) {
  final view = tester.widget<ReaderView>(find.byType(ReaderView));
  return view.spans
      .where((span) => span.id == view.currentSentenceId)
      .firstOrNull
      ?.text
      .trim();
}

Future<void> _playFrom(
  WidgetTester tester,
  FakeAudioPlayerService player,
  int sentence,
) async {
  await player.setQueue([
    ChapterProgress(
      index: 0,
      status: 'running',
      downloadUrl: 'file:///synthetic.wav',
      durationSeconds: 100,
      textOffset: _text.indexOf('Sentence number $sentence '),
    ),
  ]);
  await player.play();
  await player.seek(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  // Sentences and follow-narration page turns come from converter-core.
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  testWidgets('the highlight appears on the visible page when audio starts', (
    tester,
  ) async {
    final player = await _openReader(tester);

    await _playFrom(tester, player, 5);

    expect(_highlighted(tester), 'Sentence number 5 is here.');
  });

  testWidgets('play from here in the playing chapter moves the highlight', (
    tester,
  ) async {
    final player = await _openReader(tester);
    await _playFrom(tester, player, 0);

    await _playFrom(tester, player, 12);

    expect(_highlighted(tester), 'Sentence number 12 is here.');
  });
}
