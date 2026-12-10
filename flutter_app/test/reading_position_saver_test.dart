import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/services/reader/reading_position_saver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fake_converter_core_json.dart';

/// Counts what reaches the platform: Android rewrites the whole preferences file per write.
class _CountingStore extends InMemorySharedPreferencesStore {
  _CountingStore() : super.empty();
  final writes = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add(key);
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingStore platform;
  late MirrorAppSettings settings;

  setUp(() async {
    FakeConverterCoreJson.install();
    SharedPreferences.resetStatic();
    platform = _CountingStore();
    SharedPreferencesStorePlatform.instance = platform;
    settings = MirrorAppSettings(await SharedPreferences.getInstance());
    platform.writes.clear();
  });
  tearDown(() => FakeConverterCoreJson.install());

  ReadingPositionSaver saver({int chapterCount = 10}) => ReadingPositionSaver(
    settings: settings,
    bookId: 'book-a',
    chapterCount: chapterCount,
    debounce: const Duration(milliseconds: 50),
  );

  int writesOf(String prefix) =>
      platform.writes.where((key) => key.contains(prefix)).length;

  test('60 scroll events write the offset once, after the user stops', () async {
    final s = saver();
    for (var i = 1; i <= 60; i++) {
      s.offsetChanged(3, i * 10);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(writesOf('readPos_offset_'), 1);
    expect(settings.savedSourceOffset('book-a', 3), 600);
    await s.dispose();
  });

  test('leaving the reader writes the pending offset at once', () async {
    final s = saver();
    s.offsetChanged(2, 40);
    await s.dispose();
    expect(settings.savedSourceOffset('book-a', 2), 40);
  });

  test('a chapter change flushes the pending offset to its own chapter', () async {
    final s = saver();
    s.offsetChanged(2, 40);
    s.chapterChanged(3);
    await s.flush();
    expect(settings.savedReadingPosition('book-a'), (chapter: 3, offset: 0));
    expect(settings.savedSourceOffset('book-a', 2), 40);
    await s.dispose();
  });

  test('an unchanged position is not written again', () async {
    final s = saver();
    s.offsetChanged(3, 40);
    await s.flush();
    platform.writes.clear();
    s.offsetChanged(3, 40);
    await s.flush();
    expect(platform.writes, isEmpty);
    await s.dispose();
  });

  test('a chapter past the end of the book is refused by converter-core', () async {
    final s = saver(chapterCount: 4);
    s.offsetChanged(9, 40);
    await s.flush();
    expect(platform.writes, isEmpty);
    await s.dispose();
  });
}
