// A book's first punctuation toggle starts from the global settings, not from the defaults.
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/models/book_punctuation.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the first change keeps the global dashes choice', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final notifier = BookPunctuationNotifier(BookPunctuation(prefs), 'b');

    await notifier.change(
      (current) => current.copyWith(colons: true),
      base: const PunctuationNarration(dashes: true),
    );

    expect(notifier.state!.dashes, isTrue);
    expect(notifier.state!.colons, isTrue);
  });
}
