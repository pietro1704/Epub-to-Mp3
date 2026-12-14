import 'dart:convert';

import 'package:flutter_app/models/book_punctuation.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<BookPunctuation> store() async {
    SharedPreferences.setMockInitialValues({});
    return BookPunctuation(await SharedPreferences.getInstance());
  }

  Map<String, dynamic> punctuationOf(String json) =>
      ((jsonDecode(json) as Map)['tts_preferences']
              as Map)['punctuation_narration']
          as Map<String, dynamic>;

  test(
    'the book choice reaches the options of any job, new or resumed',
    () async {
      final book = await store();
      await book.set(
        'b1',
        const PunctuationNarration(dashes: true, colons: true),
      );
      final options = const TtsPreferences().optionsJson();

      final applied = book.applying(options, bookId: 'b1');

      expect(punctuationOf(applied), {
        'quotes': true,
        'parentheses': true,
        'dashes': true,
        'colons': true,
      });
    },
  );

  test('a book without a choice and a choice turned back off', () async {
    final book = await store();
    final options = const TtsPreferences().optionsJson();
    expect(book.applying(options, bookId: 'none'), options);

    await book.set('b1', const PunctuationNarration(dashes: true));
    final stale = book.applying(options, bookId: 'b1');
    await book.set('b1', const PunctuationNarration());
    final resumed = book.applying(stale, bookId: 'b1');
    expect(punctuationOf(resumed).containsKey('dashes'), isFalse);
  });
}
