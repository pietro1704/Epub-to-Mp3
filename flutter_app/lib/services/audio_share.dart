import 'dart:io';

import '../features/conversion/local_conversion_record.dart';

/// The chapter audio files of [job] that are finished and still on disk, in chapter order
/// (the 16e shares exactly the audio that is available).
List<String> availableAudioPaths(LocalConversionJob? job) {
  if (job == null) return const [];
  final chapters = [...job.chapters]..sort((a, b) => a.index.compareTo(b.index));
  return [
    for (final chapter in chapters)
      if (chapter.status == 'completed' &&
          chapter.outputPath != null &&
          File(chapter.outputPath!).existsSync())
        chapter.outputPath!,
  ];
}
