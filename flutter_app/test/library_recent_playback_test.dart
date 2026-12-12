import 'dart:io';

import 'package:flutter_app/features/library/library_book_facts.dart';
import 'package:flutter_app/features/library/library_recency.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/playback_recency_recorder.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_audio_player_service.dart';

BookEntity _book(String id, DateTime added, {DateTime? opened, DateTime? played}) => BookEntity(
  id: id,
  title: id,
  filePath: '/tmp/$id.epub',
  displayFilename: '$id.epub',
  addedAt: added,
  lastOpenedAt: opened,
  lastPlayedAt: played,
);

Future<void> _tick() => Future<void>.delayed(Duration.zero);

/// converter-core's order (EPUB2MP3_CONVERTER_FFI points at a built converter-ffi).
List<String> _recent(List<BookEntity> books) =>
    LibraryRecency.of(books).order(books).map((book) => book.id).toList();

/// The order and read dates come from converter-core only; Flutter CI has no Rust library.
final _withoutCore = ConverterCoreJson.available
    ? false
    : 'Set EPUB2MP3_CONVERTER_FFI to a built converter-ffi library';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 11, 1);

  group('Recently played order (converter-core)', skip: _withoutCore, () {
    test('opening a book (to read or to listen) puts it first at once, with no audio played', () {
      final a = _book('a', t0, played: t0.add(const Duration(days: 3)));
      final b = _book('b', t0.add(const Duration(days: 1)));
      final c = _book('c', t0.add(const Duration(days: 2)));
      // The user opens b just now: reading, or starting to listen. No audio is heard.
      b.lastOpenedAt = t0.add(const Duration(days: 9));
      expect(_recent([a, b, c]), ['b', 'a', 'c']);
      // Then c is opened: it takes the first place.
      c.lastOpenedAt = t0.add(const Duration(days: 10));
      expect(_recent([a, b, c]), ['c', 'b', 'a']);
    });

    test('the latest of opened and played decides: playing later moves a book ahead of one only opened', () {
      final opened = _book('opened', t0, opened: t0.add(const Duration(days: 5)));
      final played = _book('played', t0.add(const Duration(days: 1)), played: t0.add(const Duration(days: 6)));
      expect(_recent([opened, played]), ['played', 'opened']);
      opened.lastOpenedAt = t0.add(const Duration(days: 7));
      expect(_recent([opened, played]), ['opened', 'played']);
    });

    test('each book ranks by the latest of its addition, open and play', () {
      final old = _book('old', t0, played: t0.add(const Duration(days: 5)));
      final recent = _book('recent', t0.add(const Duration(days: 1)), played: t0.add(const Duration(days: 6)));
      final newUnplayed = _book('new', t0.add(const Duration(days: 8)));
      final olderUnplayed = _book('older', t0.add(const Duration(days: 2)));
      expect(
        _recent([olderUnplayed, old, newUnplayed, recent]),
        ['new', 'recent', 'old', 'older'],
      );
    });

    // LIB-RECENT-ADDED-FIRST (Pietro 2026-12-06): adding a book puts it first, and its card
    // does not claim it was read.
    test('a book just added sorts first without claiming it was read', () {
      final played = _book(
        'played',
        t0,
        opened: t0.add(const Duration(days: 2)),
        played: t0.add(const Duration(days: 4)),
      );
      final read = _book('read', t0.add(const Duration(days: 1)), opened: t0.add(const Duration(days: 3)));
      final added = _book('added', t0.add(const Duration(days: 9)));
      expect(_recent([played, read, added]), ['added', 'played', 'read']);
      final facts = LibraryBookFacts.of(
        added,
        lastReadAt: LibraryRecency.of([played, read, added]).lastReadAt('added'),
      );
      expect(facts.lastReadAt, isNull);
      expect(facts.addedAt, added.addedAt);
    });

    test('openBookFile puts the book first right away, before any audio; playing keeps it there', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LibraryStore(prefs: prefs);
      final dir = await Directory.systemTemp.createTemp('recent_open_');
      final first = File('${dir.path}/a.epub')..writeAsBytesSync(List.filled(40, 7));
      final second = File('${dir.path}/b.epub')..writeAsBytesSync(List.filled(40, 9));
      final a = await store.importBook(first.path);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final b = await store.importBook(second.path);
      expect(_recent(store.books).first, b.id, reason: 'b was added last');

      await Future<void>.delayed(const Duration(milliseconds: 5));
      await store.openBookFile(a.id);
      expect(_recent(store.books).first, a.id, reason: 'opening a (no audio) moves it to the front');
      expect(store.books.firstWhere((x) => x.id == a.id).lastPlayedAt, isNull);

      await Future<void>.delayed(const Duration(milliseconds: 5));
      store.recordPlayback(b.id);
      expect(_recent(store.books).first, b.id, reason: 'playing b afterwards moves it to the front');
      expect(LibraryStore(prefs: prefs).books.firstWhere((x) => x.id == b.id).lastPlayedAt, isNotNull, reason: 'persisted');
    });
  });

  test('lastPlayedAt survives a JSON round trip', () {
    final book = _book('a', t0, played: t0.add(const Duration(days: 1)));
    expect(BookEntity.fromJson(book.toJson()).lastPlayedAt, book.lastPlayedAt);
    expect(BookEntity.fromJson(_book('b', t0).toJson()).lastPlayedAt, isNull);
  });

  // LIB-READ-TODAY (Pietro 2026-12-06): adding a book that is already in the library moves it
  // first, but it was not read: it must not get an open or play date ("Lido hoje").
  test('re-adding a never-opened book bumps only its added date', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(prefs: await SharedPreferences.getInstance());
    final dir = await Directory.systemTemp.createTemp('recent_readd_');
    addTearDown(() => dir.delete(recursive: true));
    final first = File('${dir.path}/a.epub')..writeAsBytesSync(List.filled(40, 7));
    final second = File('${dir.path}/b.epub')..writeAsBytesSync(List.filled(40, 9));
    final a = await store.importBook(first.path);
    final addedFirst = a.addedAt;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await store.importBook(second.path);
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final again = await store.importBook(first.path);

    expect(again.id, a.id);
    expect(again.lastOpenedAt, isNull, reason: 'adding again is not opening');
    expect(again.lastPlayedAt, isNull);
    expect(again.addedAt.isAfter(b.addedAt), isTrue, reason: 'adding again bumps the added date');
    expect(again.addedAt.isAfter(addedFirst), isTrue);
  });

  test('a re-added never-opened book comes first with no read date', skip: _withoutCore, () async {
    SharedPreferences.setMockInitialValues({});
    final store = LibraryStore(prefs: await SharedPreferences.getInstance());
    final dir = await Directory.systemTemp.createTemp('recent_readd_core_');
    addTearDown(() => dir.delete(recursive: true));
    final first = File('${dir.path}/a.epub')..writeAsBytesSync(List.filled(40, 7));
    final second = File('${dir.path}/b.epub')..writeAsBytesSync(List.filled(40, 9));
    final a = await store.importBook(first.path);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await store.importBook(second.path);
    await store.openBookFile(b.id);
    await Future<void>.delayed(const Duration(milliseconds: 5));

    await store.importBook(first.path);

    final recency = LibraryRecency.of(store.books);
    expect(recency.order(store.books).map((book) => book.id), [a.id, b.id]);
    expect(recency.lastReadAt(a.id), isNull);
    expect(recency.lastReadAt(b.id), isNotNull);
    final again = store.books.firstWhere((book) => book.id == a.id);
    final facts = LibraryBookFacts.of(again, lastReadAt: recency.lastReadAt(a.id));
    expect(facts.lastReadAt, isNull, reason: 'a re-add is never a read');
    expect(facts.addedAt, again.addedAt);
    final read = LibraryBookFacts.of(again, lastReadAt: DateTime(2026, 12, 1));
    expect(read.addedAt, again.addedAt, reason: 'the card keeps Added beside Read, like the 16e');
    expect(read.lastReadAt, DateTime(2026, 12, 1));
  });

  group('PlaybackRecencyRecorder', () {
    test('records when audio becomes audible, once per play, and again after a pause or another book', () async {
      final player = FakeAudioPlayerService();
      var current = 'a';
      final played = <String>[];
      final recorder = PlaybackRecencyRecorder(player: player, bookId: () => current, onPlayed: played.add);
      addTearDown(recorder.dispose);

      await player.seek(const Duration(seconds: 1));
      await _tick();
      expect(played, isEmpty, reason: 'a position without playback is not audible');

      await player.play();
      await player.seek(const Duration(seconds: 2));
      await player.seek(const Duration(seconds: 3));
      await _tick();
      expect(played, ['a']);

      await player.pause();
      await player.play();
      await player.seek(const Duration(seconds: 4));
      await _tick();
      expect(played, ['a', 'a'], reason: 'resumed playback counts again');

      current = 'b';
      await player.seek(const Duration(seconds: 5));
      await _tick();
      expect(played, ['a', 'a', 'b']);
    });
  });
}
