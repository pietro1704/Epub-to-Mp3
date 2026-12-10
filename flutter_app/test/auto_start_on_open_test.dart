import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/services/playback/auto_start_on_open.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// AUTO-RESUME-PLAYBACK-ON-OPEN-20261209: a reopened book that was stopped mid-way starts
// playing by itself. The rule is converter-core's (EPUB2MP3_CONVERTER_FFI points at a built
// converter-ffi); this client only asks it and keeps the setting.
final _withoutCore = ConverterCoreJson.available
    ? false
    : 'Set EPUB2MP3_CONVERTER_FFI to a built converter-ffi library';

bool _start({
  bool? enabled,
  bool coldOpen = true,
  ({int chapter, double seconds})? saved = (chapter: 3, seconds: 42.5),
  double? chapterSeconds,
  int last = 9,
  bool otherAudio = false,
}) => AutoStartOnOpen.shouldStart(
  enabled: enabled,
  coldOpen: coldOpen,
  saved: saved,
  firstChapterIndex: 0,
  lastChapterIndex: last,
  savedChapterSeconds: chapterSeconds,
  otherAudioPlaying: otherAudio,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the setting is on by default and a choice is stored', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = MirrorAppSettings(prefs);
    expect(settings.resumePlaybackOnOpen, isTrue);
    await settings.setResumePlaybackOnOpen(false);
    expect(MirrorAppSettings(prefs).resumePlaybackOnOpen, isFalse);
  });

  test('the cold open is taken once per launch', () {
    AutoStartOnOpen.resetColdOpen();
    expect(AutoStartOnOpen.takeColdOpen(), isTrue);
    expect(AutoStartOnOpen.takeColdOpen(), isFalse);
  });

  group('converter-core decides', () {
    test('a book stopped mid-way starts with the setting on', () {
      expect(_start(enabled: true), isTrue);
      expect(_start(), isTrue, reason: 'unset means the default, on');
    }, skip: _withoutCore);

    test('nothing starts with the setting off', () {
      expect(_start(enabled: false), isFalse);
    }, skip: _withoutCore);

    test('a never started or finished book stays paused', () {
      expect(_start(saved: null), isFalse);
      expect(_start(saved: (chapter: 0, seconds: 0.2)), isFalse);
      expect(
        _start(saved: (chapter: 9, seconds: 99), chapterSeconds: 100, last: 9),
        isFalse,
      );
    }, skip: _withoutCore);

    test('a foreground return does not start it', () {
      expect(_start(coldOpen: false), isFalse);
    }, skip: _withoutCore);

    test("other apps' audio does not stop it (it interrupts them)", () {
      expect(_start(otherAudio: true), isTrue);
    }, skip: _withoutCore);
  });
}
