// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Epub to MP3';

  @override
  String get convertTitle => 'Convert';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get navSettings => 'Settings';

  @override
  String get readingPreferencesTitle => 'Reading preferences';

  @override
  String get readerSettingsTitle => 'Reader';

  @override
  String get readingModeDefault => 'Default for all books';

  @override
  String get readingModeBook => 'Only this book';

  @override
  String get readingUseDefault => 'Use the default';

  @override
  String get readingSpeedLabel => 'Narration speed';

  @override
  String get readingDefaultHint =>
      'Changes apply to every book without settings of its own.';

  @override
  String get readingBookHint =>
      'Changes apply only to this book. Turn off to use the default again.';

  @override
  String get readingBookScopeToggle => 'Use these settings only for this book';

  @override
  String get readerLayoutScrolling => 'Scrolling';

  @override
  String get readerLayoutChapterScrolling => 'Scroll by chapter';

  @override
  String get readerLayoutPaginated => 'Paginated';

  @override
  String get readerThemeAuto => 'Default';

  @override
  String get readerThemeLight => 'Light';

  @override
  String get readerThemeSepia => 'Sepia';

  @override
  String get readerThemeParchment => 'Parchment';

  @override
  String get readerThemePaper => 'Paper';

  @override
  String get readerThemeDark => 'Dark';

  @override
  String get readerThemeBlack => 'Black';

  @override
  String get readerThemeCustom => 'Custom';

  @override
  String get readerFontSerif => 'Serif';

  @override
  String get readerFontFamilyLabel => 'Family';

  @override
  String get readerUseBookFont => 'Use book font';

  @override
  String get readerFontSans => 'Sans';

  @override
  String get readerFontMono => 'Mono';

  @override
  String get fontSizeLabel => 'Reader font size';

  @override
  String get themeLabel => 'Theme';

  @override
  String get jobsTitle => 'Jobs';

  @override
  String get noJobs => 'No conversions yet';

  @override
  String get conversionLogTitle => 'Conversion log';

  @override
  String get conversionJobLabel => 'Job';

  @override
  String get conversionLastRecordedState => 'Last recorded state';

  @override
  String conversionLastRecordedStateValue(String state) {
    return 'Last recorded state: $state';
  }

  @override
  String get conversionLastUpdated => 'Last updated';

  @override
  String conversionRecordedAudioPath(String path) {
    return 'Recorded audio path: $path';
  }

  @override
  String conversionUnreadableRecords(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count saved conversion records could not be read.',
      one: '1 saved conversion record could not be read.',
    );
    return '$_temp0';
  }

  @override
  String get conversionStatusPending => 'Pending';

  @override
  String get conversionStatusRunning => 'Converting';

  @override
  String get conversionStatusCompleted => 'Completed';

  @override
  String get conversionStatusFailed => 'Failed';

  @override
  String get conversionStatusCancelled => 'Cancelled';

  @override
  String get conversionStatusUnknown => 'Unknown';

  @override
  String conversionHistorySaveWarning(String error) {
    return 'Conversion completed, but its history could not be saved: $error';
  }

  @override
  String get refresh => 'Refresh';

  @override
  String get readerTitle => 'Reader';

  @override
  String get tocTitle => 'Chapters';

  @override
  String get downloadAll => 'Download all';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get next => 'Next';

  @override
  String get previous => 'Previous';

  @override
  String get libraryTitle => 'Library';

  @override
  String get libraryEmpty => 'Your library is empty';

  @override
  String get addBook => 'Add a book';

  @override
  String get openBook => 'Open book';

  @override
  String get importBookFile => 'Import an EPUB or PDF file';

  @override
  String get searchPublicBooks => 'Search classic books';

  @override
  String get publicBookDownloadFailed =>
      'Could not download or import this book. Try again.';

  @override
  String get publicBookSourceOpenFailed =>
      'Could not open the publisher’s page.';

  @override
  String get removeBookTitle => 'Remove book';

  @override
  String removeBookMessage(String title) {
    return 'Remove \"$title\" from your library? The file will not be deleted.';
  }

  @override
  String get cancel => 'Cancel';

  @override
  String get remove => 'Remove';

  @override
  String get pickBookToRead => 'Pick a book to read';

  @override
  String get pickBookToReadDescription =>
      'Import an EPUB or pick a book from your library to start reading.';

  @override
  String get browseLibrary => 'Browse Library';

  @override
  String get parsingBook => 'Opening book…';

  @override
  String get parsingFailed => 'Could not open this book';

  @override
  String get retry => 'Retry';

  @override
  String get audioEngineSection => 'Audio engine';

  @override
  String get useBuiltInEngineDesc =>
      'Synthesises chapters on this device. No backend needed.';

  @override
  String get fontLabel => 'Font';

  @override
  String get layoutLabel => 'Layout';

  @override
  String get lineSpacingLabel => 'Line spacing';

  @override
  String get marginLabel => 'Margin';

  @override
  String get readerShowPageNumbers => 'Show page numbers';

  @override
  String get readerPageTurnStyle => 'Page turn';

  @override
  String get pageTurnFlip => 'Flip';

  @override
  String get pageTurnSlide => 'Slide';

  @override
  String get pageTurnNone => 'Normal';

  @override
  String get readerAlignmentLabel => 'Alignment';

  @override
  String get readerAlignmentJustified => 'Justified';

  @override
  String get readerAlignmentLeft => 'Left';

  @override
  String get autoScrollLabel => 'Auto-scroll';

  @override
  String get autoScrollDesc => 'Scroll text to follow audio playback';

  @override
  String get readerAudioTracking => 'Follow spoken text';

  @override
  String get readerAudioTrackingDescription =>
      'Highlight the current sentence and word while audio is playing.';

  @override
  String get playbackSection => 'Playback';

  @override
  String get narrateQuotationMarks => 'Narrate quotation marks';

  @override
  String get narrateQuotationMarksDescription =>
      'Say “quote” and “end quote” around quoted text.';

  @override
  String get narrateParentheses => 'Narrate parentheses';

  @override
  String get readerPunctuationNarrationTitle =>
      'Punctuation narration (this book)';

  @override
  String get narrateDashes => 'Narrate dashes';

  @override
  String get narrateColons => 'Narrate colons';

  @override
  String get narrateParenthesesDescription =>
      'Say “open paren” and “close paren” around text in parentheses.';

  @override
  String get settingsAdvancedSection => 'Advanced';

  @override
  String get exportPerformanceDiagnostics => 'Export performance diagnostics';

  @override
  String get exportPerformanceDiagnosticsDescription =>
      'Share private local timing observations for support.';

  @override
  String get exportPerformanceDiagnosticsError =>
      'Performance diagnostics could not be exported.';

  @override
  String get aboutSection => 'About';

  @override
  String get bundleIdentifierLabel => 'Bundle identifier';

  @override
  String get platformLabel => 'Platform';

  @override
  String get readerPrefsFooter =>
      'These preferences apply to every book in your library.';

  @override
  String nOfSteps(int n, int total) {
    return '$n of $total';
  }

  @override
  String get sortLastPlayed => 'Recently read or played';

  @override
  String get sortLastOpened => 'Last opened';

  @override
  String get sortTitle => 'Title';

  @override
  String get sortDateAdded => 'Date added';

  @override
  String get libraryEmptyDesc =>
      'Tap + to import an EPUB or PDF, or share one from another app.';

  @override
  String get offlineReady => 'Offline';

  @override
  String get cachingLabel => 'Caching';

  @override
  String get removeFromLibrary => 'Remove book';

  @override
  String get chooseBackupFolder => 'Choose backup folder';

  @override
  String get backUpNow => 'Back up now';

  @override
  String get desktopBackupSaved => 'Backup saved.';

  @override
  String get restoreFromBackup => 'Restore from backup';

  @override
  String desktopRestoreDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count books restored.',
      one: '1 book restored.',
    );
    return '$_temp0';
  }

  @override
  String get desktopRestoreFailed =>
      'Could not restore the backup. Choose an EpubToMp3 backup archive.';

  @override
  String get desktopBackupFailed =>
      'Could not save the backup. Check the folder and book files.';

  @override
  String get libraryExcludeFromBackup => 'Don\'t include in backup';

  @override
  String get libraryIncludeInBackup => 'Include in backup';

  @override
  String get libraryBackupChangeFailed =>
      'Could not change this book\'s backup setting.';

  @override
  String get libraryDownloadWholeBook => 'Download entire book';

  @override
  String get readerMoreOptions => 'More reader options';

  @override
  String get conversionFailed => 'Conversion failed';

  @override
  String get bookLanguageUncertain =>
      'The book\'s language could not be detected. Choose its language in Convert and try again.';

  @override
  String get downloading => 'Downloading…';

  @override
  String get downloadComplete => 'Download complete';

  @override
  String chaptersConverted(int n, int total) {
    return '$n of $total chapters';
  }

  @override
  String get drmFootnote =>
      'DRM-protected books (e.g. from Google Play or Kindle) cannot be opened.';

  @override
  String get saveForOffline => 'Save';

  @override
  String get searchInBook => 'Search';

  @override
  String get noResults => 'No results';

  @override
  String get done => 'Done';

  @override
  String get searchResultsCapped => 'Showing first 100 results';

  @override
  String get libraryColumns => 'Columns';

  @override
  String get bookLanguageTitle => 'Book language';

  @override
  String get bookLanguageAutomatic => 'Automatic detection';

  @override
  String get bookLanguageHelp =>
      'This choice applies to this book or passage. Choose Automatic detection to remove your correction.';

  @override
  String get bookLanguageInconclusive =>
      'The language could not be identified after analyzing additional passages. Choose the language for this book or passage.';

  @override
  String get bookLanguageMenu => 'Book language';

  @override
  String get bookLanguageAnalyzing => 'Analyzing the book…';

  @override
  String bookLanguageSummaryMain(String language, int percent) {
    return '$language $percent%';
  }

  @override
  String bookLanguageSummaryMainOnly(String language) {
    return '$language';
  }

  @override
  String bookLanguageSummaryWritten(String languages) {
    return 'Also written in $languages';
  }

  @override
  String bookLanguageSummaryQuoted(String languages) {
    return 'Quotes in $languages';
  }

  @override
  String bookLanguageConflict(String declared, String detected) {
    return 'The file says $declared; the text is $detected.';
  }

  @override
  String get bookLanguageDetectedSection => 'In this book';

  @override
  String get sortLibrary => 'Sort library';

  @override
  String get playbackPosition => 'Playback position';

  @override
  String get playbackSpeed => 'Playback speed';

  @override
  String get playerPreviousChapter => 'Previous chapter';

  @override
  String get playerNextChapter => 'Next chapter';

  @override
  String get sleepTimer => 'Sleep timer';

  @override
  String get sleepTimerOff => 'Off';

  @override
  String sleepTimerMinutes(int minutes) {
    return '$minutes minutes';
  }

  @override
  String get sleepTimerHour => '1 hour';

  @override
  String get albumArt => 'Album art';

  @override
  String get closePlayer => 'Close player';

  @override
  String get tableOfContents => 'Contents';

  @override
  String get allFilter => 'All books';

  @override
  String get searchLibrary => 'Search library';

  @override
  String get addNoteHint => 'Add a note…';

  @override
  String get save => 'Save';

  @override
  String get addBookmark => 'Add bookmark';

  @override
  String get bookmarkAdded => 'Bookmark added';

  @override
  String get sizeLabel => 'Size';

  @override
  String get noContentAvailable => 'No content available';

  @override
  String errorWithMessage(String message) {
    return 'Error: $message';
  }

  @override
  String get platformAndroid => 'Android';

  @override
  String get off => 'Off';

  @override
  String get ttsPrimaryNarration => 'Voice engine';

  @override
  String get ttsSecondaryNarration => 'Secondary voice';

  @override
  String get ttsFaberOffline => 'Faber medium · Offline';

  @override
  String get ttsAutomaticPiper => 'Piper · Book language';

  @override
  String get ttsDetectLanguage => 'Detect from book';

  @override
  String get ttsEdgeOnline => 'Edge · Online';

  @override
  String get ttsNoSecondary => 'None';

  @override
  String get ttsSystemOffline => 'System voice · Offline fallback';

  @override
  String get ttsUseRecommendedDefaults =>
      'Use book-language Piper with system voice fallback';

  @override
  String get ttsAllowOnlineSecondary => 'Allow online fallback';

  @override
  String get ttsOnlineSecondaryDescription =>
      'Send failed segments to Edge only when enabled. Edge uses an unofficial Microsoft endpoint that may stop working; Microsoft\'s terms apply.';

  @override
  String get ttsAutomaticSystemFallback => 'Automatic system voice fallback';

  @override
  String get ttsAutomaticSystemFallbackDescription =>
      'If selected voices fail, try an installed system voice. Turn off to use only your selected voices.';

  @override
  String get ttsFootnoteNarration => 'Read footnotes in the text';

  @override
  String get ttsFootnoteNarrationDescription =>
      'Each note is read where it is referenced, between \"Footnote N\" markers. Turn off to skip the notes.';

  @override
  String get ttsEngineSystem => 'System voice';

  @override
  String get ttsEnginePiper => 'Piper';

  @override
  String get ttsEngineEdge => 'Edge (online)';

  @override
  String get ttsVoiceBookLanguage => 'Book language';

  @override
  String get ttsVoiceSystem => 'Installed system voice';

  @override
  String get ttsVoiceEdge => 'Online speech';

  @override
  String get ttsUsePreferences => 'Use preferences';

  @override
  String get ttsAllowJobSecondary =>
      'Allow configured secondary for this conversion';

  @override
  String manualChapterProgress(int completed, int total) {
    return 'Chapters: $completed of $total';
  }

  @override
  String manualPlayChapter(int number) {
    return 'Play chapter $number';
  }

  @override
  String manualCurrentChapter(int number) {
    return 'Converting chapter $number';
  }

  @override
  String activeVoice(String name) {
    return 'Active voice: $name';
  }

  @override
  String activeVoiceSystem(String name) {
    return 'Active voice: $name (system voice)';
  }

  @override
  String ttsActualVoices(String voices) {
    return 'Used voice: $voices';
  }

  @override
  String get ttsSecondaryUsedNotice =>
      'Using the secondary voice. The primary voice will be retried periodically.';

  @override
  String get platformVoiceNotice => 'Using the system voice for this segment.';

  @override
  String platformVoiceNoticeEngine(String engine) {
    return 'Using the system voice ($engine) for this segment.';
  }

  @override
  String get localAudioStorage => 'Local audio downloads';

  @override
  String get localAudioStorageHint =>
      'Downloaded and listened audio is kept until you remove it.';

  @override
  String get removeAudioTitle => 'Remove downloaded audio?';

  @override
  String get removeAudioMessage =>
      'The book, reading position and annotations will be kept.';

  @override
  String get originalTypography => 'Original book typography';

  @override
  String get seekForwardInterval => 'Skip forward';

  @override
  String get seekBackwardInterval => 'Skip backward';

  @override
  String get remoteButtonModeTitle => 'Next and previous buttons';

  @override
  String get remoteButtonModeDescription =>
      'What the buttons of your car, headphones and lock screen do.';

  @override
  String get remoteButtonModeChapter => 'Chapter';

  @override
  String get remoteButtonModeSeconds => 'Skip seconds';

  @override
  String get resumeRewindShort => 'Rewind after a short pause';

  @override
  String get resumeRewindLong => 'Rewind after a long pause';

  @override
  String get resumeRewindOff => 'Off';

  @override
  String get resumeRewindFooter =>
      'When you resume a book you paused for under 5 minutes (brief), 5 minutes or more (short) or 1 day or more (long), it goes back this much, never past the start of the chapter. A brief pause does not rewind after you move to another place. Each book keeps its own pause time and can use its own values from the reader settings.';

  @override
  String get resumeRewindMicro => 'Rewind after a brief pause';

  @override
  String readerResumeRewindDefault(String value) {
    return 'Use default ($value)';
  }

  @override
  String fallbackChapterName(int number) {
    return 'Chapter $number';
  }

  @override
  String get ttsManualModelUnavailable =>
      'Could not prepare this narration model.';

  @override
  String get readerBookVoiceTitle => 'Voice for this book';

  @override
  String get readerNarrationModel => 'Narration model';

  @override
  String get readerFootnotes => 'Footnotes';

  @override
  String get readerFootnotesEmpty => 'No footnotes in this chapter.';

  @override
  String get openReaderAtPlayback => 'Open reader at playback position';

  @override
  String get backToFollowing => 'Back to following';

  @override
  String get goToNarratedPage => 'Go to reading';

  @override
  String get readerAppearance => 'Reader settings';

  @override
  String get readerPlayFromHere => 'Play from here';

  @override
  String get pdfAudioUnavailable => 'Audio is unavailable for this text.';

  @override
  String get errorPdfOcrRequired =>
      'This PDF has no selectable text on any page (it looks scanned). It cannot be narrated until that text is recognized (OCR).';

  @override
  String pdfPagesSkipped(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'We skipped $count PDF pages without selectable text (cover, images, or blank pages). We narrate the rest of the book.',
      one: 'We skipped 1 PDF page without selectable text (cover, image, or blank page). We narrate the rest of the book.',
    );
    return '$_temp0';
  }

  @override
  String get errorNoReadableText =>
      'No readable text could be extracted from this book.';

  @override
  String get errorEngineUnavailable =>
      'The speech converter is unavailable. Please reinstall the app or try again.';

  @override
  String get errorModelMissing =>
      'The selected narration model is not installed. Install it in Settings.';

  @override
  String get errorNoOfflineVoice =>
      'No offline voice for this book\'s language is installed on this device. Install a voice model in Settings, or add an offline system voice.';

  @override
  String get errorModelLanguage =>
      'This model does not support the language of this book. Choose a compatible model.';

  @override
  String get errorUnsupportedEngine =>
      'The selected speech engine is not supported.';

  @override
  String get errorSpeechTimeout =>
      'The voice took too long to respond. Please try again.';

  @override
  String get errorNetwork =>
      'Could not connect. Check your connection and try again.';

  @override
  String get errorRateLimited =>
      'The voice service is busy. Please try again in a moment.';

  @override
  String get errorInputUnreadable =>
      'This book could not be read. The file may be damaged.';

  @override
  String get errorUnsupportedInput => 'This kind of file is not supported.';

  @override
  String get errorConversionGeneric =>
      'The book could not be converted to audio. Please try again. Technical details are available in the logs.';

  @override
  String get errorEdgeConsentRequired =>
      'Online Edge voices need your permission. Turn on “Allow online fallback” in Settings, or choose a local voice, and try again.';

  @override
  String get modelsTitle => 'Models';

  @override
  String get readerVoiceModels => 'Voice models';

  @override
  String get modelsSubtitle => 'Choose the narration for each book language';

  @override
  String get modelsLanguagesTitle => 'Languages';

  @override
  String get modelsSystemLanguages => 'System languages';

  @override
  String get modelsPopularLanguages => 'Most popular';

  @override
  String get modelsOtherLanguages => 'All languages';

  @override
  String get modelsSystemSection => 'System';

  @override
  String get modelsSystemVoice => 'System voice';

  @override
  String get modelsPiperSection => 'Piper (on this device)';

  @override
  String get modelsEdgeSection => 'Edge (online)';

  @override
  String get modelsVoiceForEachLanguage => 'Voice for each language';

  @override
  String get modelsAllLanguages => 'All languages';

  @override
  String get modelsNeedsVoice =>
      'A book in your library needs a voice for this language';

  @override
  String get modelsRootNoVoice => 'No voice installed';

  @override
  String get modelsRootSystem => 'System';

  @override
  String get modelLicenceUnknown => 'Licence unknown';

  @override
  String modelLicencePartial(String licence) {
    return 'Dataset licence $licence (partial evidence)';
  }

  @override
  String modelLicenceCreatorDeclared(String licence) {
    return 'Model licence $licence (declared by creator)';
  }

  @override
  String modelsSizeMb(int size) {
    return '$size MB';
  }

  @override
  String get modelsAutomatic => 'Automatic';

  @override
  String get modelsAutomaticDesc =>
      'Uses the best installed model for the book';

  @override
  String get modelsLocalSection => 'On this device';

  @override
  String get modelsOnlineSection => 'Online';

  @override
  String get modelsOnlineNeedsConsent =>
      'Turn on “Allow online fallback” in Settings to use online voices';

  @override
  String get voiceSampleTooltip => 'Hear voice sample';

  @override
  String get voiceSamplePreparing =>
      'Preparing a short sample with the installed voice…';

  @override
  String get voiceSampleStop => 'Stop sample';

  @override
  String get voiceSampleFailed => 'The sample could not be played.';

  @override
  String get modelsNotInstalled => 'Tap to download and use';

  @override
  String get modelsEmpty => 'No models are available for this device';

  @override
  String get modelsLoadFailed => 'The model list could not be loaded';

  @override
  String modelsRowSubtitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count models',
      one: '1 model',
    );
    return '$_temp0';
  }

  @override
  String modelsMissingTitle(String language) {
    return 'No narration model for $language';
  }

  @override
  String get modelsMissingBody =>
      'Install a narration model for this language, then try again.';

  @override
  String get modelsMissingAction => 'Open Models';

  @override
  String bookLanguagesMissingModels(String languages) {
    return 'This book also has passages in $languages. No voice is installed for them, so they are read with the main voice.';
  }

  @override
  String get convertChooseFile => 'Choose EPUB or PDF';

  @override
  String get convertEngine => 'Engine';

  @override
  String get convertVoice => 'Voice';

  @override
  String get convertLanguage => 'Language';

  @override
  String get convertLanguageOptional =>
      'Language code (e.g. en, pt) — optional';

  @override
  String get convertLanguagePortuguese => 'Portuguese';

  @override
  String get convertLanguageEnglish => 'English';

  @override
  String get convertLanguageSpanish => 'Spanish';

  @override
  String get convertChapterRange => 'Chapter range (e.g. 3-7) — optional';

  @override
  String get convertChapterRangeHelp =>
      'Leave empty to convert the whole book.';

  @override
  String get convertChapterPicker => 'Chapters';

  @override
  String get convertChapterPickerAll => 'All chapters';

  @override
  String get convertChapterPickerRange => 'Range';

  @override
  String get convertChapterPickerFrom => 'From';

  @override
  String get convertChapterPickerTo => 'To';

  @override
  String get convertChapterPickerFromA11y => 'First chapter';

  @override
  String get convertChapterPickerToA11y => 'Last chapter';

  @override
  String get convertChapterPickerNoBook =>
      'Choose a book to pick its chapters.';

  @override
  String get convertOptions => 'Options';

  @override
  String get convertOptionsManagedLocally =>
      'Cover and audio processing options are managed by the local converter.';

  @override
  String get convertIncludeCover => 'Include cover';

  @override
  String get convertNormalizeAudio => 'Normalize audio';

  @override
  String get convertClearCache => 'Clear cache before run';

  @override
  String get convertForceReprocess => 'Force reprocess';

  @override
  String get convertStart => 'Start conversion';

  @override
  String get convertHistory => 'History';

  @override
  String get convertAddToQueue => 'Add to queue';

  @override
  String get convertQueueWaiting => 'Waiting';

  @override
  String get convertQueuePaused => 'Paused';

  @override
  String get convertQueueRunning => 'Running';

  @override
  String get convertQueueDone => 'Done';

  @override
  String get convertQueueFailed => 'Failed';

  @override
  String get convertQueueCancelled => 'Cancelled';

  @override
  String get convertQueuePause => 'Pause';

  @override
  String get convertQueueResume => 'Resume';

  @override
  String get convertQueueReorder => 'Reorder';

  @override
  String get tocDownloadAll => 'Download for offline';

  @override
  String get tocCancelDownloads => 'Cancel downloads';

  @override
  String get tocRetryFailed => 'Retry failed chapters';

  @override
  String get tocRemoveDownloads => 'Remove downloads';

  @override
  String get tocRemoveDownloadsMessage =>
      'All downloaded MP3s of this book will be deleted.';

  @override
  String get tocDownloaded => 'downloaded';

  @override
  String get tocAudioPreparing => 'Preparing audio';

  @override
  String get tocDownloadChapter => 'Download chapter';

  @override
  String get tocRemoveDownload => 'Remove download';

  @override
  String tocRemoveDownloadMessage(String chapter) {
    return 'Remove the downloaded MP3 for \"$chapter\"? You can download it again later.';
  }

  @override
  String get tocDownloadFailed => 'Download failed';

  @override
  String get tocAudioReady => 'Audio ready';

  @override
  String get tocAudioConverting => 'Converting audio';

  @override
  String get tocAudioFailed => 'Audio failed';

  @override
  String get readerHighlight => 'Highlight';

  @override
  String get readerAddNote => 'Add Note';

  @override
  String get readerRemoveHighlight => 'Remove highlight';

  @override
  String get readerPassageLanguage => 'Passage language';

  @override
  String libraryMetaProgress(int percent, int current, int total) {
    return '$percent% · ch. $current of $total';
  }

  @override
  String libraryMetaPageProgress(int percent, int current, int total) {
    return '$percent% · p. $current of $total';
  }

  @override
  String get libraryMetaAudioNone => 'Not converted';

  @override
  String libraryMetaAudioPartial(int done, int total) {
    return 'Audio $done of $total';
  }

  @override
  String get libraryMetaAudioComplete => 'Complete audio';

  @override
  String libraryMetaPages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pages',
      one: '1 page',
    );
    return '$_temp0';
  }

  @override
  String libraryMetaChapters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chapters',
      one: '1 chapter',
    );
    return '$_temp0';
  }

  @override
  String libraryMetaAdded(String date) {
    return 'Added $date';
  }

  @override
  String libraryMetaLastRead(String date) {
    return 'Read $date';
  }

  @override
  String get silenceTrimLabel => 'Silence trimming';

  @override
  String get silenceTrimDescription =>
      'Shorter pauses in new audio. Existing audio changes only when converted again. Titles and chapter ends keep their pauses.';

  @override
  String get silenceTrimOff => 'Off';

  @override
  String get silenceTrimLight => 'Light';

  @override
  String get silenceTrimMedium => 'Medium';

  @override
  String get silenceTrimStrong => 'Strong';

  @override
  String get chapterRename => 'Rename chapter';

  @override
  String get chapterRenameReset => 'Use automatic name';

  @override
  String get chapterRenameSave => 'Save';

  @override
  String get resumeChoiceTitle => 'Continue from where?';

  @override
  String resumeChoiceMessage(String reader, String audio, String time) {
    return 'You are in chapter $reader. The audio stopped in chapter $audio ($time).';
  }

  @override
  String resumeChoiceFromHere(String reader) {
    return 'Listen from here (chapter $reader)';
  }

  @override
  String resumeChoiceBackToAudio(String audio, String time) {
    return 'Back to the audio (chapter $audio, $time)';
  }

  @override
  String pdfResumeChoiceMessage(String reader, String audio, String time) {
    return 'You are on page $reader. The audio stopped on page $audio ($time).';
  }

  @override
  String pdfResumeChoiceFromHere(String reader) {
    return 'Listen from here (page $reader)';
  }

  @override
  String pdfResumeChoiceBackToAudio(String audio, String time) {
    return 'Back to the audio (page $audio, $time)';
  }

  @override
  String get manualAddToLibrary => 'Add to library';

  @override
  String get manualAddedToLibrary => 'Added to the library with its audio.';

  @override
  String get manualExportAudio => 'Export audio';

  @override
  String get manualExportOneFile => 'One file for the whole book';

  @override
  String get manualExportPerChapter => 'One file per chapter (NN - title)';

  @override
  String get manualExportNeedsPiper =>
      'MP3 export needs the Piper voice. This audio was not narrated with Piper.';

  @override
  String get manualExportChooseFolder => 'Choose folder';

  @override
  String manualExportDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files exported.',
      one: '1 file exported.',
    );
    return '$_temp0';
  }

  @override
  String get manualExportFailed => 'Could not export the audio.';

  @override
  String get readerLinkUnavailable =>
      'This link has no destination in the book.';

  @override
  String get readerLinkGoToPosition => 'Go to position';

  @override
  String ocrRecognizingPage(int page, int total) {
    return 'Recognizing text: page $page of $total';
  }

  @override
  String get storageTotal => 'Total';

  @override
  String get noDownloadedBooks => 'No downloaded books';

  @override
  String get clearAllDownloads => 'Clear all book downloads';

  @override
  String get clearAllDownloadsConfirmTitle => 'Clear all downloads?';

  @override
  String get clearAllDownloadsConfirmMessage =>
      'All offline MP3s and generated chapter audio caches will be deleted.';

  @override
  String removeBookDownloadConfirmMessage(String title) {
    return 'Downloaded audio for $title will be removed from this device.';
  }

  @override
  String storageUnrecognizedAudioMessage(int count) {
    return 'Audio that could not be safely identified was preserved. Folders preserved: $count.';
  }

  @override
  String playerRemaining(String time) {
    return '$time remaining';
  }

  @override
  String get playerPreparingAudio => 'Preparing audio…';

  @override
  String get modelInstallPreparing => 'Preparing download';

  @override
  String modelInstallDownloading(int percent) {
    return 'Downloading · $percent%';
  }

  @override
  String modelInstallDownloadingDetail(int percent, String speed, String eta) {
    return 'Downloading · $percent% · $speed/s · $eta left';
  }

  @override
  String get modelInstallVerifying => 'Verifying download';

  @override
  String get modelInstallPublishing => 'Installing verified model';

  @override
  String get modelInstallCompleted => 'Installation completed';

  @override
  String get modelInstallCancelled => 'Installation cancelled';

  @override
  String get modelInstallFailed => 'Installation failed';

  @override
  String modelRemoveConfirmTitle(String model) {
    return 'Remove $model?';
  }

  @override
  String get modelRemoveConfirmMessage =>
      'Only this model\'s installed files will be removed.';

  @override
  String get storageSection => 'Storage';

  @override
  String get storageUsage => 'Storage used';

  @override
  String get storageOfflineAudio => 'Downloaded audiobook audio';

  @override
  String get storageTemporaryAudio => 'Temporary generated audio';

  @override
  String get storageFooter =>
      'The bar includes offline MP3s and generated TTS cache. The budget is 2 GB by default.';

  @override
  String get storageRefresh => 'Refresh storage usage';

  @override
  String get manageDownloads => 'Manage book downloads';

  @override
  String get manageDownloadsDescription =>
      'View or remove downloaded audio by book';

  @override
  String get clearTemporaryAudio => 'Clear temporary generated audio';

  @override
  String get clearTemporaryAudioConfirmTitle => 'Clear temporary audio?';

  @override
  String get clearTemporaryAudioConfirmMessage =>
      'Generated audio that was not downloaded will be removed. Downloaded audiobook audio will remain.';

  @override
  String get storageRemovalFailedTitle => 'Could not finish removing audio';

  @override
  String get storageRemovalFailedMessage =>
      'Some files may already have been removed. Check storage and permissions, then try again.';

  @override
  String get insufficientStorageTitle => 'Storage is full';

  @override
  String get insufficientStorageMessage =>
      'There is not enough free space to continue creating audio. Manage book downloads to free space; existing downloads will remain until you remove them.';

  @override
  String playerEstimatedRemaining(String time) {
    return 'About $time remaining';
  }

  @override
  String playerChapterOf(int current, int total) {
    return 'Chapter $current of $total';
  }

  @override
  String get playerDivergenceListen => 'Listen from this page';

  @override
  String playerDivergenceListenPage(int page) {
    return 'Listen from this page (p. $page)';
  }

  @override
  String get playerDivergenceReturn => 'Back to the audio';

  @override
  String get modelStateNotInspected => 'Status not checked';

  @override
  String get modelStateNotInstallable => 'Not installable';

  @override
  String get modelStateNotInstalled => 'Not installed';

  @override
  String get modelStateCorrupted => 'Installation corrupted';

  @override
  String get modelStateUpdateRequired => 'Update required';

  @override
  String get modelStateInstalled => 'Installed';

  @override
  String get modelStateReady => 'Ready';

  @override
  String get modelStateUnavailable => 'Runtime unavailable';

  @override
  String get modelInstallDownloadFailed => 'Download failed';

  @override
  String get modelInstallVerificationFailed =>
      'The downloaded model could not be verified';

  @override
  String modelInstallInsufficientSpace(String required, String available) {
    return 'Not enough space: $required required, $available available';
  }

  @override
  String get modelInstallTermsRequired =>
      'Accept the current model terms before installation.';

  @override
  String get modelTermsAcceptTitle => 'Accept model terms';

  @override
  String get modelTermsAccept => 'Accept terms';

  @override
  String get modelActionRevokeTerms => 'Revoke terms acceptance';

  @override
  String get playbackFooter =>
      'These intervals apply to the mini player, the full player and the system media controls.';

  @override
  String get resumePlaybackOnOpenTitle => 'Resume playback when the app opens';

  @override
  String get resumePlaybackOnOpenDescription =>
      'A book you stopped part-way keeps playing from where you left off when you open the app.';

  @override
  String get settingsProjectOnGithub => 'Project on GitHub';

  @override
  String get discoveryLanguageAll => 'All languages';

  @override
  String get discoveryLanguagePt => 'Portuguese';

  @override
  String get discoveryLanguageEn => 'English';

  @override
  String get discoveryGutenbergRights =>
      'Project Gutenberg · Public domain in the U.S. Check the edition’s rights where you live.';

  @override
  String get discoveryWikisourceRights =>
      'Wikisource · Public domain or free licence (CC BY-SA).';

  @override
  String get discoveryBrazilCatalog =>
      'Brazil · Browse MEC Livros (opens browser)';

  @override
  String get discoveryMore => 'More results';

  @override
  String get discoverySearching => 'Searching book catalogs…';

  @override
  String get discoverySearchFailed => 'Search unavailable. Try again.';

  @override
  String get discoverySearchTimedOut =>
      'The catalog is slow to answer. Try again in a moment.';

  @override
  String get discoveryGutenbergUnavailable =>
      'Project Gutenberg search is unavailable. Showing verified editions that match your search.';

  @override
  String get keepScreenOnTitle => 'Keep screen on';

  @override
  String get keepScreenOnDescription =>
      'The screen stays on while a book is open in the reader.';

  @override
  String get libraryChangeCover => 'Change cover';

  @override
  String get coverTitle => 'Choose a cover';

  @override
  String get coverSearchHint => 'Title and author';

  @override
  String get coverSearching => 'Searching for covers…';

  @override
  String get coverEmpty =>
      'No covers found. Try another search or choose an image.';

  @override
  String get coverOffline =>
      'You appear to be offline. Covers from the book and your own images still work.';

  @override
  String get coverUnavailable =>
      'No covers found, and some sources did not answer. Try again later or choose an image.';

  @override
  String get coverRecommended => 'Recommended';

  @override
  String get coverUse => 'Use this cover';

  @override
  String get coverChooseImage => 'Choose image…';

  @override
  String get coverRestore => 'Original cover';

  @override
  String get coverFailed => 'That image could not be used.';

  @override
  String get coverFromBook => 'From the book';

  @override
  String get coverYourImage => 'Your image';
}
