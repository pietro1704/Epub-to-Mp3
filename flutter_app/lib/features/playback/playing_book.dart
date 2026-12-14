import 'package:flutter/foundation.dart';

import '../conversion/converter_core_json.dart';
import 'audio_player_interface.dart';

/// Whether [bookId] is the book the shared player holds
/// (PLAYING-BOOK-IDENTITY-IN-CORE-20261214). converter-core decides; this only asks it.
bool isPlayingBook(
  String? playingBookId,
  String? bookId, {
  ConverterCoreJson? core,
}) {
  try {
    final answer = (core ?? ConverterCoreJson.shared).playingBook({
      'playingBookId': playingBookId,
      'bookId': bookId,
    });
    return answer?['isPlaying'] == true;
  } on Object catch (error) {
    debugPrint('Playing book check unavailable: $error');
    return false;
  }
}

extension PlayingBookOfPlayer on AudioPlayerInterface {
  /// Whether the player holds [bookId] (never true for a missing or blank id).
  bool holdsBook(String? bookId) => isPlayingBook(currentBookId, bookId);
}
