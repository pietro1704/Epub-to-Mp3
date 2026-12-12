import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

// Following narration asks the map for the page and the sentence on the UI isolate for every
// audio position. The cost is compared with one copy of the chapter on the same machine, so the
// guard does not depend on its speed.
void main() {
  setUpAll(FakeConverterCoreJson.install);

  test('following a 1,000-page PDF stays cheap', () {
    final pages = [
      for (var p = 0; p < 1000; p++)
        [
          for (var l = 0; l < 30; l++)
            'Page $p line $l has some plain words to narrate here.',
        ].join('\n'),
    ];
    final text = pages.join('\n');
    final map = PdfReadingAudioMap([
      FulltextChapter(index: 1, name: 'a', text: text, sourcePath: 'page-1'),
    ], pages);
    final at = text.length - 2000;

    var clock = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      expect(text.runes.toList(), isNotEmpty);
    }
    final copy = clock.elapsedMicroseconds / 20 / 1000;
    clock = Stopwatch()..start();
    for (var tick = 0; tick < 100; tick++) {
      expect(map.pageAt(chapterPosition: 0, scalarOffset: at), 998);
      expect(
        map.displayRange(chapterPosition: 0, start: at, end: at + 40)?.page,
        998,
      );
    }
    final perTick = clock.elapsedMicroseconds / 100 / 1000;
    // ignore: avoid_print
    print('TIMING follow=$perTick ms/position copy=$copy ms');
    expect(perTick, lessThan(copy / 20));
  });
}
