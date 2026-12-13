import 'package:flutter_riverpod/legacy.dart';

import '../../services/audio_share.dart' show availableAudioPaths;
import 'storage/local_conversion_store.dart';

/// What the library's "Download whole book" does for one book (the iOS rule).
enum WholeBookDownloadPlan {
  /// The book already has converted audio on disk: keep every chapter offline, converting only the
  /// missing ones, with no Convert screen.
  download,

  /// Nothing was converted yet: the Convert screen shows the book and waits for the user.
  convert,
}

WholeBookDownloadPlan wholeBookDownloadPlan(
  String bookId,
  LocalConversionHistory? history,
) {
  final hasAudio =
      history?.jobs.any(
        (job) => job.bookId == bookId && availableAudioPaths(job).isNotEmpty,
      ) ??
      false;
  return hasAudio
      ? WholeBookDownloadPlan.download
      : WholeBookDownloadPlan.convert;
}

/// The book id the reader should download whole as soon as it has loaded; the reader clears it.
final wholeBookDownloadRequestProvider = StateProvider<String?>((ref) => null);
