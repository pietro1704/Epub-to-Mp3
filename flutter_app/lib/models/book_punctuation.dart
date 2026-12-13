import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'tts_preferences.dart';

/// The punctuation narration each book was given from the reading menu, by book id. A book
/// without an entry follows the defaults; the choice applies from the next audio generated.
class BookPunctuation {
  BookPunctuation(this._prefs);

  static const preferenceKey = 'book.punctuation.v1';

  final SharedPreferences _prefs;

  Map<String, dynamic> _all() {
    try {
      final decoded = jsonDecode(_prefs.getString(preferenceKey) ?? '{}');
      return decoded is Map ? Map<String, dynamic>.from(decoded) : {};
    } on FormatException {
      return {};
    }
  }

  PunctuationNarration? forBook(String bookId) {
    final entry = _all()[bookId];
    return entry is Map ? PunctuationNarration.fromJson(entry) : null;
  }

  Future<void> set(String bookId, PunctuationNarration value) =>
      _prefs.setString(
        preferenceKey,
        jsonEncode({
          ..._all(),
          bookId: {
            'quotes': value.quotes,
            'parentheses': value.parentheses,
            'dashes': value.dashes,
            'colons': value.colons,
          },
        }),
      );
}
