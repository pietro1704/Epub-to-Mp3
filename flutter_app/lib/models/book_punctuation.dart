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

  /// Puts the book's choice into Rust conversion options JSON, for a new job and for one
  /// being resumed alike; a book without a choice keeps the options as they are.
  String applying(String optionsJson, {required String bookId}) {
    final choice = forBook(bookId);
    if (choice == null) return optionsJson;
    final options = Map<String, dynamic>.from(jsonDecode(optionsJson) as Map);
    final preferences = options['tts_preferences'];
    if (preferences is! Map) return optionsJson;
    options['tts_preferences'] = {
      ...preferences,
      'punctuation_narration': choice.toJson(),
    };
    return jsonEncode(options);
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
