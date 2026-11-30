import 'dart:async';

import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/services/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the page texts are read while the narration text is still loading', () async {
    final book = Completer<EbookFulltext?>();
    var pagesRequested = false;

    final map = loadPdfReadingAudioMap(
      readBook: () => book.future,
      readPageTexts: () async {
        pagesRequested = true;
        return const ['page'];
      },
    );
    await Future<void>.delayed(Duration.zero);

    expect(pagesRequested, isTrue);
    book.complete(null);
    expect(await map, isNull);
  });

  test('a page read that fails for an unparsed book stays silent', () async {
    final map = loadPdfReadingAudioMap(
      readBook: () async => null,
      readPageTexts: () => Future.error(StateError('unreadable PDF')),
    );

    expect(await map, isNull);
  });
}
