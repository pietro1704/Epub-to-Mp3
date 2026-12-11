/// Applies a speed picked in a player menu: the player now, then the book's own speed when a book is
/// open (so it returns with the book) or the general speed when none is.
Future<void> choosePlaybackSpeed({
  required double speed,
  required String? bookId,
  required Future<void> Function(double speed) applyToPlayer,
  required Future<void> Function(String bookId, double speed) writeBookSpeed,
  required Future<void> Function(double speed) writeGeneralSpeed,
}) async {
  await applyToPlayer(speed);
  if (bookId == null) {
    await writeGeneralSpeed(speed);
  } else {
    await writeBookSpeed(bookId, speed);
  }
}
