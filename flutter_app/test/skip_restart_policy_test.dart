import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/reader/narration_switch_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

String _book() => List.generate(40, (i) => 'Frase número ${i + 1} do capítulo, com algum texto para falar em voz alta.').join(' ');

String _spoken(FulltextChapter chapter, int sourceOffset) =>
    String.fromCharCodes(chapter.text.runes.skip(sourceOffset));

void main() {
  final chapter = FulltextChapter(index: 3, text: _book());

  setUp(() {
    if (!ConverterCoreJson.available) FakeConverterCoreJson.install();
  });
  tearDown(() => ConverterCoreJson.shared = null);

  test('forward skip outside the audio restarts at the sentence converter-core predicts', () {
    // 40 sentences * 13 words = 520 words -> 156 s at converter-core's 200 wpm baseline;
    // 30 s lands around 30/156 of the chapter (~528 scalars, snapped to sentence start 476).
    final restart = skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 0, targetSeconds: 30);
    expect(restart, isNotNull);
    expect(restart!.chapterIndex, 2, reason: 'the book position, not FulltextChapter.index');
    expect(_spoken(chapter, restart.textOffset), startsWith('Frase número'));
    expect(restart.textOffset, inInclusiveRange(450, 545), reason: 'the sentence starting at or before 30 s at 200 wpm');
  });

  test('the job start shifts the estimate (a restarted job begins mid-chapter)', () {
    final fromStart = skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 0, targetSeconds: 10)!;
    final fromMiddle = skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 600, targetSeconds: 10)!;
    expect(fromMiddle.textOffset, greaterThan(fromStart.textOffset + 400));
  });

  test('backward skip lands earlier in the text and never before the chapter start', () {
    final back = skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 900, targetSeconds: 0)!;
    expect(back.textOffset, lessThanOrEqualTo(900));
    final clamped = skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 0, targetSeconds: -5)!;
    expect(clamped.textOffset, 0);
  });

  test('a target beyond the chapter text is left to the next-chapter logic', () {
    expect(skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 0, targetSeconds: 100000), isNull);
  });

  test('unusable input gives no restart', () {
    expect(skipRestartPosition(chapter: chapter, position: 2, startSourceOffset: 0, targetSeconds: double.nan), isNull);
    expect(skipRestartPosition(chapter: FulltextChapter(index: 0, text: ''), position: 0, startSourceOffset: 0, targetSeconds: 5), isNull);
  });
}
