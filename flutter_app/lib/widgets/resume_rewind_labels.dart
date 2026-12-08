import '../l10n/app_localizations.dart';
import '../models/app_settings.dart';
import '../services/playback/resume_rewind.dart';

/// The row title of the [length] pause rewind, in Settings and in a book's
/// reader settings.
String resumeRewindTitle(AppLocalizations t, RewindLength length) =>
    switch (length) {
      RewindLength.micro => t.resumeRewindMicro,
      RewindLength.short => t.resumeRewindShort,
      RewindLength.long => t.resumeRewindLong,
    };

/// A rewind choice: Off for 0, otherwise its seconds.
String resumeRewindLabel(AppLocalizations t, int seconds) =>
    seconds == 0 ? t.resumeRewindOff : '$seconds s';

/// The app-wide [length] rewind saved in Settings; null uses converter-core's default.
int? resumeRewindSetting(PlaybackSettings settings, RewindLength length) =>
    switch (length) {
      RewindLength.micro => settings.resumeRewindMicroSeconds,
      RewindLength.short => settings.resumeRewindShortSeconds,
      RewindLength.long => settings.resumeRewindLongSeconds,
    };
