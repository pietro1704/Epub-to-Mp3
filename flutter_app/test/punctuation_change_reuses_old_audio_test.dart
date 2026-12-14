// PUNCTUATION-CHANGE-REUSES-OLD-AUDIO-20261213: turning dashes or colons on or off must
// not keep playing audio made with the old choice.
import 'dart:convert';

import 'package:flutter_app/features/conversion/local_conversion_job.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ConversionJobCoordinator coordinator;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    coordinator = ConversionJobCoordinator(
      LocalConversionJobStore(await SharedPreferences.getInstance()),
    );
  });

  String options({bool dashes = false}) => jsonEncode({
    'tts_preferences': TtsPreferences(
      punctuationNarration: PunctuationNarration(dashes: dashes),
    ).toJson(),
  });

  Future<LocalConversionJob> readyJob() async {
    var job = await coordinator.createJob(
      bookId: 'b',
      jobId: 'j',
      conversionOptionsJson: options(),
      chapters: const [
        LocalConversionChapterSpec(0, 'One'),
        LocalConversionChapterSpec(1, 'Two'),
      ],
    );
    for (final index in [0, 1]) {
      job = await coordinator.completeChapter(job, index, '/audio/$index.mp3');
    }
    return job;
  }

  test('a changed punctuation choice sends ready chapters back to be made again', () async {
    final job = await readyJob();

    final next = await coordinator.applyOptions(job, options(dashes: true));

    expect(next.conversionOptionsJson, options(dashes: true));
    expect(next.chapters.map((c) => c.status), ['pending', 'pending']);
    expect(next.chapters.map((c) => c.outputPath), [null, null]);
  });

  test('the same choice keeps the ready audio', () async {
    final job = await readyJob();

    final next = await coordinator.applyOptions(job, options());

    expect(next.chapters.map((c) => c.status), ['completed', 'completed']);
  });
}
