/// The source chapter a local playback start requests when nothing is queued yet.
///
/// [shown] is the chapter the reader shows (null before its first frame),
/// [lastDisplayed] the last chapter it displayed and [saved] the saved listening
/// chapter. An automatic start on a cold open ([fromSavedPlace]) resumes the saved
/// listening place, as the iPhone does: the reader's chapter is only where the
/// user browsed to, not where the book was heard.
int playbackStartChapter({
  required int? shown,
  required int? lastDisplayed,
  required int? saved,
  bool fromSavedPlace = false,
}) => fromSavedPlace
    ? saved ?? shown ?? lastDisplayed ?? 0
    : shown ?? lastDisplayed ?? saved ?? 0;
