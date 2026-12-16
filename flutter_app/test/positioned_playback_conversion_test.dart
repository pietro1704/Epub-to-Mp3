import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/conversion/local_conversion_job.dart';
import 'package:flutter_app/features/conversion/rust_playback_conversion.dart';
import 'package:flutter_app/features/conversion/reused_chapter_audio.dart';

class PositionedProbe extends UnavailableEmbeddedConverter implements PositionedChapterConverter {
  int? requestedOffset;
  bool wrongIdentity = false;
  @override
  Future<ConvertedChapterAudio> convertPositionedChapter({required String inputPath,
    required String outputPath, required int chapterIndex, required int textOffset, String? optionsJson,
    Future<void> Function(GrowingChapterAudioSource)? onFirstAudio}) async {
    requestedOffset = textOffset;
    final file = File('$outputPath/chapter.mp3')..writeAsBytesSync([1, 2, 3]);
    return ConvertedChapterAudio(chapterIndex: chapterIndex, path: file.path,
      title: 'Selected words', textOffset: wrongIdentity ? 0 : textOffset);
  }
}
void main() {
  for (final wrong in [false, true]) {
    test('positioned conversion ${wrong ? "rejects mismatched" : "persists exact"} source offsets', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('positioned-listen-');
      final changes = StreamController<int>.broadcast();
      final converter = PositionedProbe()..wrongIdentity = wrong;
      final service = RustPlaybackConversionService(converter: converter,
        coordinator: ConversionJobCoordinator(LocalConversionJobStore(prefs)));
      var completions = 0;
      final result = service.convert(bookId: 'book', jobId: 'partial', inputPath: '/book.epub',
        outputDirectory: root.path, chapters: [FulltextChapter(index: 0, text: 'á🙂 Selected words.')],
        initialChapterIndex: 0, initialTextOffset: 3, playbackChapterChanges: changes.stream,
        isActive: () => true, onChapterCompleted: (_, _, _) async { completions++; });
      try {
        if (wrong) { await expectLater(result, throwsStateError); expect(completions, 0); }
        else {
          final job = await result;
          expect(job.chapters.single.textOffset, 3);
          expect(job.coversFullSource([0]), isFalse);
          expect(LocalConversionJob.fromJson(job.toJson()).chapters.single.textOffset, 3);
          expect(completions, 1);
        }
        expect(converter.requestedOffset, 3);
      } finally { await changes.close(); await root.delete(recursive: true); }
    });
  }

  test('listening from an unreadable (scanned) chapter starts at the next readable one', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final root = await Directory.systemTemp.createTemp('positioned-scanned-');
    final changes = StreamController<int>.broadcast();
    final converter = PositionedProbe();
    final service = RustPlaybackConversionService(converter: converter,
      coordinator: ConversionJobCoordinator(LocalConversionJobStore(prefs)));
    final converted = <int>[];
    final result = service.convert(bookId: 'book', jobId: 'scanned', inputPath: '/book.pdf',
      outputDirectory: root.path,
      chapters: [FulltextChapter(index: 0, text: ''), FulltextChapter(index: 1, text: 'Readable words.')],
      initialChapterIndex: 0, playbackChapterChanges: changes.stream, isActive: () => true,
      onChapterCompleted: (chapter, _, _) async { converted.add(chapter.index); });
    try {
      await result;
      expect(converted, [1]);
      expect(converter.requestedOffset, 0);
    } finally { await changes.close(); await root.delete(recursive: true); }
  });

  for (final reusable in [false, true]) {
    test(
      'a finished chapter file ${reusable ? "that covers" : "that does not cover"} the chosen place '
      '${reusable ? "is not synthesized again" : "is synthesized again"}',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final root = await Directory.systemTemp.createTemp('positioned-reuse-');
        final changes = StreamController<int>.broadcast();
        final converter = PositionedProbe();
        final coordinator = ConversionJobCoordinator(
          LocalConversionJobStore(prefs),
        );
        final audio = File('${root.path}/done.mp3')
          ..writeAsBytesSync([1, 2, 3]);
        var job = await coordinator.createJob(
          bookId: 'book',
          jobId: 'listen',
          chapters: [
            const LocalConversionChapterSpec(0, 'Chapter 0'),
          ],
        );
        job = await coordinator.completeChapter(job, 0, audio.path);
        final service = RustPlaybackConversionService(
          converter: converter,
          coordinator: coordinator,
        );
        try {
          await service.convert(
            bookId: 'book',
            jobId: 'listen',
            inputPath: '/book.epub',
            outputDirectory: root.path,
            chapters: [
              FulltextChapter(
                index: 0,
                text: 'Um dois. Três quatro. Cinco seis.',
              ),
            ],
            initialChapterIndex: 0,
            initialTextOffset: 10,
            reusableChapters: reusable ? {0} : const {},
            playbackChapterChanges: changes.stream,
            isActive: () => true,
          );
          expect(converter.requestedOffset, reusable ? isNull : 10);
        } finally {
          await changes.close();
          await root.delete(recursive: true);
        }
      },
    );
  }

  test('the seek of a reused file is the core\'s, and an unreadable file keeps today\'s behavior', () async {
    final root = await Directory.systemTemp.createTemp('reused-seek-');
    try {
      final broken = File('${root.path}/broken.mp3')
        ..writeAsBytesSync([1, 2, 3]);
      Map<String, dynamic>? core(Map<String, dynamic> request) => {
        'seekMs': 1500,
      };
      Duration? seek(int stored, int requested, String path) =>
          reusedChapterSeek(
            sentenceTiming: core,
            chapterIndex: 0,
            text: 'a. b.',
            storedOffset: stored,
            requestedOffset: requested,
            audioPath: path,
          );
      expect(seek(0, 0, broken.path), Duration.zero);
      expect(seek(0, 3, broken.path), isNull);
      expect(seek(0, 3, '${root.path}/missing.mp3'), isNull);
      expect(
        reusedChapterSeek(
          sentenceTiming: null,
          chapterIndex: 0,
          text: 'a.',
          storedOffset: 0,
          requestedOffset: 1,
          audioPath: broken.path,
        ),
        isNull,
      );
    } finally {
      await root.delete(recursive: true);
    }
  });
}
