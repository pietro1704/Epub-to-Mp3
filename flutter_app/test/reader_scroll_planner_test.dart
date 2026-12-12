// READER-CONTINUOUS-SCROLL (Flutter binding): the Dart face of the shared Rust model in
// converter-core (`reader::continuous`). The transport is faked here; the contract JSON is the
// one documented in the Rust module.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/reader/reader_scroll_planner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<Map<String, dynamic>> sent;
  ReaderScrollPlanner planner(Map<String, dynamic> reply) {
    sent = [];
    return ReaderScrollPlanner((request) async {
      sent.add(jsonDecode(request) as Map<String, dynamic>);
      return jsonEncode(reply);
    });
  }

  test(
    'planWindow sends the camelCase contract and decodes the window',
    () async {
      final window =
          await planner({
            'window': {'first': 1, 'last': 3},
          }).planWindow(
            chapterCount: 6,
            position: const ReaderScrollPosition(chapter: 2, offset: 10),
            heights: const [null, 900, 1000, null, null, null],
            estimate: 1500,
            viewport: 600,
          );
      expect(window, const ScrollWindow(first: 1, last: 3));
      expect(sent.single['op'], 'plan_window');
      expect(sent.single['chapterCount'], 6);
      expect(sent.single['position'], {'chapter': 2, 'offset': 10.0});
      expect(sent.single['heights'], [null, 900.0, 1000.0, null, null, null]);
    },
  );

  test('resolve and windowOffset move between a window offset and a chapter position', () async {
    final resolved =
        await planner({
          'position': {'chapter': 1, 'offset': 50.0},
        }).resolve(
          window: const ScrollWindow(first: 0, last: 2),
          heights: const [100, 200, 300],
          estimate: 1500,
          windowOffset: 150,
        );
    expect(resolved, const ReaderScrollPosition(chapter: 1, offset: 50));
    expect(sent.single['op'], 'resolve');
    final offset = await planner({'windowOffset': 150.0}).windowOffset(
      window: const ScrollWindow(first: 0, last: 2),
      heights: const [100, 200, 300],
      estimate: 1500,
      position: const ReaderScrollPosition(chapter: 1, offset: 50),
    );
    expect(offset, 150);
  });

  test('follow holds, or scrolls with the target the model chose', () async {
    final hold = await planner({'action': 'hold'}).follow(
      chapterCount: 3,
      window: const ScrollWindow(first: 0, last: 2),
      heights: const [100, 200, 300],
      estimate: 1500,
      viewport: 600,
      windowOffset: 0,
      playing: const ReaderScrollPosition(chapter: 1, offset: 10),
      userScrolledRecently: true,
    );
    expect(hold, isA<FollowHold>());
    expect(sent.single['userScrolledRecently'], true);
    final move =
        await planner({
          'action': 'scroll_to',
          'window': {'first': 1, 'last': 2},
          'windowOffset': 40.0,
          'position': {'chapter': 2, 'offset': 5.0},
        }).follow(
          chapterCount: 3,
          window: const ScrollWindow(first: 0, last: 2),
          heights: const [100, 200, 300],
          estimate: 1500,
          viewport: 600,
          windowOffset: 0,
          playing: const ReaderScrollPosition(chapter: 2, offset: 5),
          userScrolledRecently: false,
        );
    expect(move, isA<FollowScrollTo>());
    expect((move as FollowScrollTo).windowOffset, 40);
    expect(move.position, const ReaderScrollPosition(chapter: 2, offset: 5));
  });

  test(
    'a missing library answers null so the reader keeps per-chapter scrolling',
    () async {
      final none = ReaderScrollPlanner((_) async => null);
      expect(
        await none.planWindow(
          chapterCount: 2,
          position: const ReaderScrollPosition(chapter: 0, offset: 0),
          heights: const [null, null],
          estimate: 1500,
          viewport: 600,
        ),
        isNull,
      );
      expect(none.isAvailable, isFalse);
    },
  );

  test(
    'the shared planner reaches converter-core through the FFI seam',
    () async {
      final core = ConverterCoreJson(
        DynamicLibrary.open(Platform.environment['TTS_TEST_FFI_LIBRARY']!),
      );
      ConverterCoreJson.shared = core;
      addTearDown(() => ConverterCoreJson.shared = null);
      final window = await ReaderScrollPlanner.instance.planWindow(
        chapterCount: 6,
        position: const ReaderScrollPosition(chapter: 2, offset: 10),
        heights: const [null, 900, 1000, null, null, null],
        estimate: 1500,
        viewport: 600,
      );
      expect(window, isNotNull);
      expect(window!.contains(2), isTrue);
      expect(ReaderScrollPlanner.instance.isAvailable, isTrue);
    },
    skip: Platform.environment['TTS_TEST_FFI_LIBRARY'] == null
        ? 'Set TTS_TEST_FFI_LIBRARY'
        : false,
  );
}
