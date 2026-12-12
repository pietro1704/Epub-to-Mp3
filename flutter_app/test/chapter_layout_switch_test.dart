import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_app/models/ebook_fulltext.dart';
import 'package:flutter_app/features/library/storage/bookmark_store.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/library/storage/chapter_layout_switch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _folded = [FulltextChapter(index: 1, text: 'One two')];
const _perFile = [
  FulltextChapter(index: 1, text: 'One'),
  FulltextChapter(index: 2, text: 'two'),
];

class _Converter extends UnavailableEmbeddedConverter
    implements FoldedLayoutParser {
  int foldedParses = 0;

  @override
  Future<EbookFulltext> parse({
    required String inputPath,
    String jobId = '',
  }) async => const EbookFulltext(jobId: 'book', chapters: _perFile);

  @override
  Future<EbookFulltext> parseFolded({required String inputPath}) async {
    foldedParses++;
    return const EbookFulltext(jobId: 'book', chapters: _folded);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('moves saved data once and keeps offline copies out of reach', () async {
    SharedPreferences.setMockInitialValues({
      'readPos_ch_book': 0,
      'readPos_sourceChapter_book': 0,
      'readPos_offset_book': 5,
      'bookmarks.v1':
          '[{"id":"m","bookId":"book","chapterIndex":0,"chapterTitle":"One",'
          '"startChar":5,"endChar":5,"selectedText":"",'
          '"color":"yellow","createdAt":"2026-11-30T00:00:00.000Z"}]',
    });
    final prefs = await SharedPreferences.getInstance();
    final documents = await Directory.systemTemp.createTemp('layout-switch-');
    addTearDown(() => documents.delete(recursive: true));
    final old = File('${documents.path}/downloads/book/chapter_1.mp3')
      ..createSync(recursive: true)
      ..writeAsStringSync('old audio');
    final converter = _Converter();
    final bookmarks = BookmarkStore(prefs: prefs);

    Future<void> run() => switchChapterLayout(
      bookId: 'book',
      inputPath: '/books/a.epub',
      converter: converter,
      prefs: prefs,
      bookmarks: bookmarks,
      documents: () async => documents,
    );
    await run();
    await run();

    expect(prefs.getInt('readPos_ch_book'), 1);
    expect(prefs.getInt('readPos_offset_book'), 1);
    expect(converter.foldedParses, 1);
    expect(bookmarks.bookmarks.single.chapterIndex, 1);
    expect(old.existsSync(), isFalse);
    expect(
      File('${documents.path}/downloads-folded-layout/book/chapter_1.mp3')
          .readAsStringSync(),
      'old audio',
    );
  });

  test('Android asks Rust for one chapter per file', () async {
    const channel = MethodChannel(AndroidEmbeddedConverter.channelName);
    final asked = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') return {'engineReady': true};
      if (call.method == 'parse' || call.method == 'convert') {
        asked.add((call.arguments as Map)['perFile']);
        throw PlatformException(code: 'EMBEDDED_CONVERTER_UNAVAILABLE');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final converter = AndroidEmbeddedConverter(channel: channel);

    for (final call in <Future<Object?> Function()>[
      () => converter.parse(inputPath: 'a.epub'),
      () => converter.convert(inputPath: 'a.epub', outputPath: 'out'),
      () => converter.convertChapter(
        inputPath: 'a.epub',
        outputPath: 'out',
        chapterIndex: 0,
      ),
      () => converter.parseFolded(inputPath: 'a.epub'),
    ]) {
      await expectLater(call(), throwsA(anything));
    }

    expect(asked, [true, true, true, false]);
  });
}
