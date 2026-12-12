import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/features/playback/growing_chapter_audio_source.dart';
import 'package:flutter_app/features/reader/narration_switch_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'support/fake_converter_core_json.dart';
import 'support/mock_just_audio_platform.dart';

// Synthetic text only. Every stretch below is timed on purpose so that the share of the audio
// heard never matches the share of the text read: the chapter clock alone names a wrong sentence.
const _story =
    'Alpha walks home. Alpha rests there.\n\n'
    'Beta paints a door. Beta waits.\n\n'
    'Gamma sings alone. Gamma leaves late.\n\n'
    'Delta counts birds.';

FulltextChapter _chapter(String text) =>
    FulltextChapter(index: 0, name: 'Chapter', text: text);

/// One stretch of a timeline: [text] is heard from [start] for [seconds]; [second] names the
/// sentence that starts [secondAt] seconds into the stretch.
Map<String, Object?> _stretch(
  String chapter,
  String text,
  double start,
  double seconds, {
  String? second,
  double? secondAt,
  bool note = false,
}) {
  final offset = chapter.indexOf(text);
  expect(offset, isNonNegative, reason: text);
  return {
    'audioStart': start,
    'duration': seconds,
    'sourceOffset': offset,
    'sourceLength': text.length,
    if (second != null)
      'marks': [
        {'sourceOffset': chapter.indexOf(second), 'audioStart': secondAt},
      ],
    if (note)
      'note': {
        'number': '1',
        'sourceStart': offset + text.length,
        'sourceEnd': offset + text.length + 1,
      },
  };
}

Map<String, Object?> _timeline(List<Map<String, Object?>> spans) => {
  'version': 1,
  'spans': spans,
};

/// The sentence the app names [seconds] into a file [fileSeconds] long whose audio starts at
/// [textOffset], through the function the reader highlight, the PDF highlight and the saved
/// listening position all use. Without an [anchoredOffset] that is the chapter clock.
String? _sentence(
  String text,
  int? anchoredOffset, {
  required double seconds,
  required double fileSeconds,
  int textOffset = 0,
}) {
  final chapter = _chapter(text);
  final position = queuedAudioSentenceStart(
    chapter: chapter,
    position: 0,
    audio: ChapterProgress(
      index: 0,
      status: 'completed',
      textOffset: textOffset,
    ),
    seconds: seconds,
    durationSeconds: fileSeconds,
    anchoredOffset: anchoredOffset,
  );
  if (position == null) return null;
  final spans = chapter.splitSentences();
  final id = sentenceIdAtSourceOffset(chapter, spans, position.textOffset);
  return spans.where((span) => span.id == id).firstOrNull?.text;
}

/// The sentence named while the file described by [timeline] plays at [seconds].
String? _heard(
  String text,
  Map<String, Object?> timeline,
  double seconds, {
  required double fileSeconds,
  int textOffset = 0,
}) => _sentence(
  text,
  NarrationTimeline.fromJson(timeline)
      ?.sourceOffsetAt(seconds, fileSeconds: fileSeconds),
  seconds: seconds,
  fileSeconds: fileSeconds,
  textOffset: textOffset,
);

/// The whole story: the first paragraph is read slowly, the others quickly.
final _wholeStory = _timeline([
  _stretch(
    _story,
    'Alpha walks home. Alpha rests there.',
    0,
    8,
    second: 'Alpha rests there.',
    secondAt: 5,
  ),
  _stretch(
    _story,
    'Beta paints a door. Beta waits.',
    8,
    2,
    second: 'Beta waits.',
    secondAt: 1.2,
  ),
  _stretch(
    _story,
    'Gamma sings alone. Gamma leaves late.',
    10,
    2,
    second: 'Gamma leaves late.',
    secondAt: 1,
  ),
  _stretch(_story, 'Delta counts birds.', 12, 1),
]);

/// A converter that answers with the timeline or anchor registered for the length of a tag.
class _TaggedConverter extends FakeConverterCoreJson {
  final timelines = <int, Map<String, Object?>>{};
  final anchors = <int, Map<String, Object?>>{};

  @override
  NarrationTimeline? narrationTimeline(Uint8List tag) =>
      NarrationTimeline.fromJson(timelines[tag.length]);

  @override
  ChunkAnchor? chunkAnchor(Uint8List tag) =>
      ChunkAnchor.fromJson(anchors[tag.length]);
}

/// A playable MP3 (0.312 s) behind an ID3 tag of [padding] empty bytes: `10 + padding` long.
Future<File> _audioFile(Directory directory, String name, int padding) =>
    File('${directory.path}/$name').writeAsBytes([
      0x49,
      0x44,
      0x33,
      3,
      0,
      0,
      0,
      0,
      0,
      padding,
      ...List.filled(padding, 0),
      ...File('../tests/fixtures/audio/mono-24000-48k.mp3').readAsBytesSync(),
    ]);

/// The offset the player reports once it has read the tag of the file it plays.
Future<int?> _reported(AudioPlayerService player, Duration position) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    final offset = player.estimatedSourceOffsetAt(position);
    if (offset != null) return offset;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return null;
}

void main() {
  // Sentences and follow-narration page turns come from converter-core.
  setUp(FakeConverterCoreJson.install);
  tearDown(() => ConverterCoreJson.shared = null);

  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a file that starts at the third paragraph names the text it speaks',
    () {
      // "Play from here" on the third paragraph: the file holds that paragraph and the last one.
      final offset = _story.indexOf('Gamma sings alone.');
      final timeline = _timeline([
        _stretch(
          _story,
          'Gamma sings alone. Gamma leaves late.',
          0,
          8,
          second: 'Gamma leaves late.',
          secondAt: 6,
        ),
        _stretch(_story, 'Delta counts birds.', 8, 2),
      ]);
      String? at(double seconds) => _heard(
        _story,
        timeline,
        seconds,
        fileSeconds: 10,
        textOffset: offset,
      );

      expect(at(0.2), 'Gamma sings alone.');
      expect(at(5.5), 'Gamma sings alone.');
      expect(at(7.5), 'Gamma leaves late.');
      expect(at(8.1), 'Delta counts birds.');
    },
  );

  test('the sentence changes with the audio at every paragraph boundary', () {
    String? at(double seconds) =>
        _heard(_story, _wholeStory, seconds, fileSeconds: 13);

    expect(at(4.9), 'Alpha walks home.');
    expect(at(7.9), 'Alpha rests there.');
    expect(at(8.1), 'Beta paints a door.');
    expect(at(9.9), 'Beta waits.');
    expect(at(10.1), 'Gamma sings alone.');
    expect(at(11.9), 'Gamma leaves late.');
    expect(at(12.1), 'Delta counts birds.');
  });

  test('a narrated footnote holds its sentence and the text after it keeps '
      'its place', () {
    const text =
        'Alpha walks home. Alpha rests there.\n\n'
        'Beta paints a door.\n\n'
        'Gamma sings alone. Gamma leaves late.\n\n'
        'Delta counts birds.';
    final timeline = _timeline([
      _stretch(
        text,
        'Alpha walks home. Alpha rests there.',
        0,
        4,
        second: 'Alpha rests there.',
        secondAt: 2,
      ),
      _stretch(text, 'Beta paints a door.', 4, 2),
      // The note is read for eight seconds; it has no text of its own in the chapter.
      _stretch(text, 'Beta paints a door.', 6, 8, note: true),
      _stretch(
        text,
        'Gamma sings alone. Gamma leaves late.',
        14,
        4,
        second: 'Gamma leaves late.',
        secondAt: 2,
      ),
      _stretch(text, 'Delta counts birds.', 18, 2),
    ]);
    String? at(double seconds) =>
        _heard(text, timeline, seconds, fileSeconds: 20);

    expect(at(5), 'Beta paints a door.');
    expect(at(6.5), 'Beta paints a door.');
    expect(at(13.5), 'Beta paints a door.');
    expect(at(14.2), 'Gamma sings alone.');
    expect(at(16.5), 'Gamma leaves late.');
    expect(at(18.5), 'Delta counts birds.');
  });

  test('a heading pause and a skipped note body never shift the sentence', () {
    const text =
        'Chapter One.\n\n'
        'Alpha walks home. Alpha rests there.\n\n'
        'Note one. This note body is long and it is never read aloud here.\n\n'
        'Gamma sings alone. Gamma leaves late.';
    final timeline = _timeline([
      // One second of speech and the two seconds of silence after a heading.
      _stretch(text, 'Chapter One.', 0, 3),
      _stretch(
        text,
        'Alpha walks home. Alpha rests there.',
        3,
        4,
        second: 'Alpha rests there.',
        secondAt: 2,
      ),
      // The note body is skipped: no stretch of the audio speaks it.
      _stretch(
        text,
        'Gamma sings alone. Gamma leaves late.',
        7,
        4,
        second: 'Gamma leaves late.',
        secondAt: 2,
      ),
    ]);
    String? at(double seconds) =>
        _heard(text, timeline, seconds, fileSeconds: 11);

    expect(at(2.8), 'Chapter One.');
    expect(at(3.2), 'Alpha walks home.');
    expect(at(6.8), 'Alpha rests there.');
    expect(at(7.2), 'Gamma sings alone.');
    expect(at(10.5), 'Gamma leaves late.');
  });

  test('seeking to the middle of the chapter names the text heard there', () {
    String? at(double seconds) =>
        _heard(_story, _wholeStory, seconds, fileSeconds: 13);

    // Forward into the last paragraph, back into the first, then to the middle.
    expect(at(12.5), 'Delta counts birds.');
    expect(at(1), 'Alpha walks home.');
    expect(at(9.5), 'Beta waits.');
    expect(at(6), 'Alpha rests there.');
    expect(at(10.5), 'Gamma sings alone.');
  });

  test(
    'a timeline is read stretch by stretch and a malformed one is refused',
    () {
      final offset = _story.indexOf('Beta paints a door.');
      // A single stretch without a length runs to the end of its file (a streamed chunk, or a
      // file with one segment).
      final open = NarrationTimeline.fromJson({
        'version': 1,
        'spans': [
          {'audioStart': 0.0, 'sourceOffset': offset, 'sourceLength': 31},
        ],
      });
      expect(open?.sourceOffsetAt(0, fileSeconds: 4), offset);
      expect(open?.sourceOffsetAt(2, fileSeconds: 4), offset + 15);
      // Until the player knows the length of the file only the start is known.
      expect(open?.sourceOffsetAt(2), offset);
      // Past the end of a stretch its last character is held.
      final whole = NarrationTimeline.fromJson(_wholeStory);
      expect(whole?.sourceOffsetAt(60, fileSeconds: 13), _story.length - 1);
      expect(whole?.sourceOffsetAt(-1, fileSeconds: 13), isNull);

      for (final malformed in <Object?>[
        null,
        {'version': 2, 'spans': _wholeStory['spans']},
        {'version': 1, 'spans': <Object?>[]},
        {
          'version': 1,
          'spans': [
            {'audioStart': 2.0, 'sourceOffset': 0, 'sourceLength': 4},
            {'audioStart': 1.0, 'sourceOffset': 4, 'sourceLength': 4},
          ],
        },
        {
          'version': 1,
          'spans': [
            {'audioStart': 0.0, 'sourceOffset': 0, 'sourceLength': 0},
          ],
        },
      ]) {
        expect(
          NarrationTimeline.fromJson(malformed),
          isNull,
          reason: '$malformed',
        );
      }
    },
  );

  test('a streamed footnote holds the end of the sentence before it', () async {
    final converter = _TaggedConverter()
      ..anchors[14] = _stretch(
        _story,
        'Alpha walks home. Alpha rests there.',
        0,
        0.312,
      )
      ..anchors[18] = _stretch(
        _story,
        'Alpha walks home. Alpha rests there.',
        0,
        0.312,
        note: true,
      );
    for (final anchor in converter.anchors.values) {
      anchor['version'] = 1;
    }
    ConverterCoreJson.shared = converter;
    addTearDown(() => ConverterCoreJson.shared = null);
    final directory = await Directory.systemTemp.createTemp('note-chunk-');
    addTearDown(() => directory.delete(recursive: true));
    final live = GrowingChapterAudioSource('note-chunk');
    await live.append(0, (await _audioFile(directory, 'text.mp3', 4)).path);
    await live.append(1, (await _audioFile(directory, 'note.mp3', 8)).path);
    String? at(int milliseconds) => _sentence(
      _story,
      live.sourceOffsetAt(Duration(milliseconds: milliseconds)),
      seconds: milliseconds / 1000,
      fileSeconds: 0.624,
    );

    expect(at(20), 'Alpha walks home.');
    expect(at(300), 'Alpha rests there.');
    // The note chunk starts at 312 ms: the highlight must not go back to the first sentence.
    expect(at(330), 'Alpha rests there.');
    expect(at(600), 'Alpha rests there.');
  });

  group('a finished chapter file in the player', () {
    late AudioPlayerService player;
    late _TaggedConverter converter;
    late Directory directory;

    setUp(() async {
      JustAudioPlatform.instance = MockJustAudioPlatform();
      converter = _TaggedConverter();
      ConverterCoreJson.shared = converter;
      directory = await Directory.systemTemp.createTemp('timeline-');
      player = AudioPlayerService(
        player: AudioPlayer(
          handleInterruptions: false,
          handleAudioSessionActivation: false,
        ),
      );
    });

    tearDown(() async {
      await player.dispose();
      ConverterCoreJson.shared = null;
      await directory.delete(recursive: true);
    });

    Future<void> queue(File file) => player.setQueue([
      ChapterProgress(
        index: 0,
        name: 'Chapter',
        status: 'completed',
        downloadUrl: Uri.file(file.path).toString(),
      ),
    ]);

    test('names the text of the stretch being heard', () async {
      converter.timelines[14] = _wholeStory;
      await queue(await _audioFile(directory, 'chapter.mp3', 4));

      final offset = await _reported(player, const Duration(seconds: 9));
      expect(
        _sentence(_story, offset, seconds: 9, fileSeconds: 13),
        'Beta paints a door.',
      );
      expect(
        _sentence(
          _story,
          player.estimatedSourceOffsetAt(const Duration(seconds: 6)),
          seconds: 6,
          fileSeconds: 13,
        ),
        'Alpha rests there.',
      );
    });

    test(
      'a replaced file never answers with the timeline it replaced',
      () async {
        converter.timelines[14] = _wholeStory;
        converter.timelines[18] = _timeline([
          _stretch(_story, 'Delta counts birds.', 0, 13),
        ]);
        await queue(await _audioFile(directory, 'first.mp3', 4));
        expect(
          await _reported(player, const Duration(seconds: 1)),
          allOf(isNotNull, lessThan(_story.indexOf('Alpha rests there.'))),
        );

        await queue(await _audioFile(directory, 'second.mp3', 8));
        // Never the first file's answer, not even while the second file's tag is being read.
        expect(
          player.estimatedSourceOffsetAt(const Duration(seconds: 1)),
          anyOf(isNull, greaterThanOrEqualTo(_story.indexOf('Delta'))),
        );
        expect(
          await _reported(player, const Duration(seconds: 1)),
          allOf(isNotNull, greaterThanOrEqualTo(_story.indexOf('Delta'))),
        );
      },
    );

    test('a file without a timeline keeps the chapter clock', () async {
      await queue(await _audioFile(directory, 'plain.mp3', 4));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        player.estimatedSourceOffsetAt(const Duration(seconds: 1)),
        isNull,
      );
    });
  });
}
