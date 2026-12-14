import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/features/playback/playing_book.dart';

import 'support/fake_converter_core_json.dart';

void main() {
  final core = FakeConverterCoreJson();

  test('only the book the player holds is the playing one', () {
    expect(isPlayingBook('a', 'a', core: core), isTrue);
    expect(isPlayingBook('a', 'b', core: core), isFalse);
  });

  test('nothing loaded or a blank id is never the playing book', () {
    expect(isPlayingBook(null, 'a', core: core), isFalse);
    expect(isPlayingBook('a', null, core: core), isFalse);
    expect(isPlayingBook('', '', core: core), isFalse);
  });
}
