import 'package:flutter_app/features/reader/narration_switch_policy.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a long chapter is resolved per position tick without rescanning it',
    () {
      final sentences = [
        for (var i = 0; i < 3000; i++) 'Sentence number $i is here. ' * 1,
      ];
      final text = sentences.join();
      final spans = <SentenceSpan>[];
      var at = 0;
      for (var i = 0; i < sentences.length; i++) {
        spans.add(
          SentenceSpan(
            id: 's$i',
            text: sentences[i],
            startChar: at,
            endChar: at + sentences[i].length,
          ),
        );
        at += sentences[i].length;
      }
      final chapter = FulltextChapter(index: 0, text: text);

      expect(sentenceIdAtSourceOffset(chapter, spans, 0), 's0');
      expect(
        sentenceIdAtSourceOffset(chapter, spans, spans[1500].startChar + 3),
        's1500',
      );
      expect(
        sentenceIdAtSourceOffset(chapter, spans, text.length + 10),
        's2999',
      );

      final watch = Stopwatch()..start();
      for (var tick = 0; tick < 300; tick++) {
        sentenceIdAtSourceOffset(
          chapter,
          spans,
          spans[2500 + tick % 400].startChar + 1,
        );
      }
      expect(
        watch.elapsedMilliseconds,
        lessThan(150),
        reason: 'one tick must not walk the whole chapter',
      );
    },
  );
}
