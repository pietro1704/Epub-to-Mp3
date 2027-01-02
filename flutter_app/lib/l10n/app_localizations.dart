import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
    Locale('pt'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Epub to MP3'**
  String get appTitle;

  /// No description provided for @convertTitle.
  ///
  /// In en, this message translates to:
  /// **'Convert'**
  String get convertTitle;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @readingPreferencesTitle.
  ///
  /// In en, this message translates to:
  /// **'Reading preferences'**
  String get readingPreferencesTitle;

  /// No description provided for @readerSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Reader'**
  String get readerSettingsTitle;

  /// No description provided for @readingModeDefault.
  ///
  /// In en, this message translates to:
  /// **'Default for all books'**
  String get readingModeDefault;

  /// No description provided for @readingModeBook.
  ///
  /// In en, this message translates to:
  /// **'Only this book'**
  String get readingModeBook;

  /// No description provided for @readingUseDefault.
  ///
  /// In en, this message translates to:
  /// **'Use the default'**
  String get readingUseDefault;

  /// No description provided for @readingSpeedLabel.
  ///
  /// In en, this message translates to:
  /// **'Narration speed'**
  String get readingSpeedLabel;

  /// No description provided for @readingDefaultHint.
  ///
  /// In en, this message translates to:
  /// **'Changes apply to every book without settings of its own.'**
  String get readingDefaultHint;

  /// No description provided for @readingBookHint.
  ///
  /// In en, this message translates to:
  /// **'Changes apply only to this book. Turn off to use the default again.'**
  String get readingBookHint;

  /// No description provided for @readingBookScopeToggle.
  ///
  /// In en, this message translates to:
  /// **'Use these settings only for this book'**
  String get readingBookScopeToggle;

  /// No description provided for @readerLayoutScrolling.
  ///
  /// In en, this message translates to:
  /// **'Scrolling'**
  String get readerLayoutScrolling;

  /// No description provided for @readerLayoutChapterScrolling.
  ///
  /// In en, this message translates to:
  /// **'Scroll by chapter'**
  String get readerLayoutChapterScrolling;

  /// No description provided for @readerLayoutPaginated.
  ///
  /// In en, this message translates to:
  /// **'Paginated'**
  String get readerLayoutPaginated;

  /// No description provided for @readerThemeAuto.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get readerThemeAuto;

  /// No description provided for @readerThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get readerThemeLight;

  /// No description provided for @readerThemeSepia.
  ///
  /// In en, this message translates to:
  /// **'Sepia'**
  String get readerThemeSepia;

  /// No description provided for @readerThemeParchment.
  ///
  /// In en, this message translates to:
  /// **'Parchment'**
  String get readerThemeParchment;

  /// No description provided for @readerThemePaper.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get readerThemePaper;

  /// No description provided for @readerThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get readerThemeDark;

  /// No description provided for @readerThemeBlack.
  ///
  /// In en, this message translates to:
  /// **'Black'**
  String get readerThemeBlack;

  /// No description provided for @readerThemeCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get readerThemeCustom;

  /// No description provided for @readerFontSerif.
  ///
  /// In en, this message translates to:
  /// **'Serif'**
  String get readerFontSerif;

  /// No description provided for @readerFontFamilyLabel.
  ///
  /// In en, this message translates to:
  /// **'Family'**
  String get readerFontFamilyLabel;

  /// No description provided for @readerUseBookFont.
  ///
  /// In en, this message translates to:
  /// **'Use book font'**
  String get readerUseBookFont;

  /// No description provided for @readerFontSans.
  ///
  /// In en, this message translates to:
  /// **'Sans'**
  String get readerFontSans;

  /// No description provided for @readerFontMono.
  ///
  /// In en, this message translates to:
  /// **'Mono'**
  String get readerFontMono;

  /// No description provided for @fontSizeLabel.
  ///
  /// In en, this message translates to:
  /// **'Reader font size'**
  String get fontSizeLabel;

  /// No description provided for @themeLabel.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get themeLabel;

  /// No description provided for @jobsTitle.
  ///
  /// In en, this message translates to:
  /// **'Jobs'**
  String get jobsTitle;

  /// No description provided for @noJobs.
  ///
  /// In en, this message translates to:
  /// **'No conversions yet'**
  String get noJobs;

  /// No description provided for @conversionLogTitle.
  ///
  /// In en, this message translates to:
  /// **'Conversion log'**
  String get conversionLogTitle;

  /// No description provided for @conversionJobLabel.
  ///
  /// In en, this message translates to:
  /// **'Job'**
  String get conversionJobLabel;

  /// No description provided for @conversionLastRecordedState.
  ///
  /// In en, this message translates to:
  /// **'Last recorded state'**
  String get conversionLastRecordedState;

  /// No description provided for @conversionLastRecordedStateValue.
  ///
  /// In en, this message translates to:
  /// **'Last recorded state: {state}'**
  String conversionLastRecordedStateValue(String state);

  /// No description provided for @conversionLastUpdated.
  ///
  /// In en, this message translates to:
  /// **'Last updated'**
  String get conversionLastUpdated;

  /// No description provided for @conversionRecordedAudioPath.
  ///
  /// In en, this message translates to:
  /// **'Recorded audio path: {path}'**
  String conversionRecordedAudioPath(String path);

  /// No description provided for @conversionUnreadableRecords.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 saved conversion record could not be read.} other{{count} saved conversion records could not be read.}}'**
  String conversionUnreadableRecords(int count);

  /// No description provided for @conversionStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get conversionStatusPending;

  /// No description provided for @conversionStatusRunning.
  ///
  /// In en, this message translates to:
  /// **'Converting'**
  String get conversionStatusRunning;

  /// No description provided for @conversionStatusCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get conversionStatusCompleted;

  /// No description provided for @conversionStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get conversionStatusFailed;

  /// No description provided for @conversionStatusCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get conversionStatusCancelled;

  /// No description provided for @conversionStatusUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get conversionStatusUnknown;

  /// No description provided for @conversionHistorySaveWarning.
  ///
  /// In en, this message translates to:
  /// **'Conversion completed, but its history could not be saved: {error}'**
  String conversionHistorySaveWarning(String error);

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @readerTitle.
  ///
  /// In en, this message translates to:
  /// **'Reader'**
  String get readerTitle;

  /// No description provided for @tocTitle.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get tocTitle;

  /// No description provided for @downloadAll.
  ///
  /// In en, this message translates to:
  /// **'Download all'**
  String get downloadAll;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @previous.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get previous;

  /// No description provided for @libraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryTitle;

  /// No description provided for @libraryEmpty.
  ///
  /// In en, this message translates to:
  /// **'Your library is empty'**
  String get libraryEmpty;

  /// No description provided for @addBook.
  ///
  /// In en, this message translates to:
  /// **'Add a book'**
  String get addBook;

  /// No description provided for @openBook.
  ///
  /// In en, this message translates to:
  /// **'Open book'**
  String get openBook;

  /// No description provided for @importBookFile.
  ///
  /// In en, this message translates to:
  /// **'Import an EPUB or PDF file'**
  String get importBookFile;

  /// No description provided for @searchPublicBooks.
  ///
  /// In en, this message translates to:
  /// **'Search classic books'**
  String get searchPublicBooks;

  /// No description provided for @publicBookDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not download or import this book. Try again.'**
  String get publicBookDownloadFailed;

  /// No description provided for @publicBookSourceOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the publisher’s page.'**
  String get publicBookSourceOpenFailed;

  /// No description provided for @removeBookTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove book'**
  String get removeBookTitle;

  /// No description provided for @removeBookMessage.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{title}\" from your library? The file will not be deleted.'**
  String removeBookMessage(String title);

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @pickBookToRead.
  ///
  /// In en, this message translates to:
  /// **'Pick a book to read'**
  String get pickBookToRead;

  /// No description provided for @pickBookToReadDescription.
  ///
  /// In en, this message translates to:
  /// **'Import an EPUB or pick a book from your library to start reading.'**
  String get pickBookToReadDescription;

  /// No description provided for @browseLibrary.
  ///
  /// In en, this message translates to:
  /// **'Browse Library'**
  String get browseLibrary;

  /// No description provided for @parsingBook.
  ///
  /// In en, this message translates to:
  /// **'Opening book…'**
  String get parsingBook;

  /// No description provided for @parsingFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open this book'**
  String get parsingFailed;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @audioEngineSection.
  ///
  /// In en, this message translates to:
  /// **'Audio engine'**
  String get audioEngineSection;

  /// No description provided for @useBuiltInEngineDesc.
  ///
  /// In en, this message translates to:
  /// **'Synthesises chapters on this device. No backend needed.'**
  String get useBuiltInEngineDesc;

  /// No description provided for @fontLabel.
  ///
  /// In en, this message translates to:
  /// **'Font'**
  String get fontLabel;

  /// No description provided for @layoutLabel.
  ///
  /// In en, this message translates to:
  /// **'Layout'**
  String get layoutLabel;

  /// No description provided for @lineSpacingLabel.
  ///
  /// In en, this message translates to:
  /// **'Line spacing'**
  String get lineSpacingLabel;

  /// No description provided for @marginLabel.
  ///
  /// In en, this message translates to:
  /// **'Margin'**
  String get marginLabel;

  /// No description provided for @readerShowPageNumbers.
  ///
  /// In en, this message translates to:
  /// **'Show page numbers'**
  String get readerShowPageNumbers;

  /// No description provided for @readerPageTurnStyle.
  ///
  /// In en, this message translates to:
  /// **'Page turn'**
  String get readerPageTurnStyle;

  /// No description provided for @pageTurnFlip.
  ///
  /// In en, this message translates to:
  /// **'Flip'**
  String get pageTurnFlip;

  /// No description provided for @pageTurnSlide.
  ///
  /// In en, this message translates to:
  /// **'Slide'**
  String get pageTurnSlide;

  /// No description provided for @pageTurnNone.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get pageTurnNone;

  /// No description provided for @readerAlignmentLabel.
  ///
  /// In en, this message translates to:
  /// **'Alignment'**
  String get readerAlignmentLabel;

  /// No description provided for @readerAlignmentJustified.
  ///
  /// In en, this message translates to:
  /// **'Justified'**
  String get readerAlignmentJustified;

  /// No description provided for @readerAlignmentLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get readerAlignmentLeft;

  /// No description provided for @autoScrollLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto-scroll'**
  String get autoScrollLabel;

  /// No description provided for @autoScrollDesc.
  ///
  /// In en, this message translates to:
  /// **'Scroll text to follow audio playback'**
  String get autoScrollDesc;

  /// No description provided for @readerAudioTracking.
  ///
  /// In en, this message translates to:
  /// **'Follow spoken text'**
  String get readerAudioTracking;

  /// No description provided for @readerAudioTrackingDescription.
  ///
  /// In en, this message translates to:
  /// **'Highlight the current sentence and word while audio is playing.'**
  String get readerAudioTrackingDescription;

  /// No description provided for @playbackSection.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get playbackSection;

  /// No description provided for @narrateQuotationMarks.
  ///
  /// In en, this message translates to:
  /// **'Narrate quotation marks'**
  String get narrateQuotationMarks;

  /// No description provided for @narrateQuotationMarksDescription.
  ///
  /// In en, this message translates to:
  /// **'Say “quote” and “end quote” around quoted text.'**
  String get narrateQuotationMarksDescription;

  /// No description provided for @narrateParentheses.
  ///
  /// In en, this message translates to:
  /// **'Narrate parentheses'**
  String get narrateParentheses;

  /// No description provided for @readerPunctuationNarrationTitle.
  ///
  /// In en, this message translates to:
  /// **'Punctuation narration (this book)'**
  String get readerPunctuationNarrationTitle;

  /// No description provided for @narrateDashes.
  ///
  /// In en, this message translates to:
  /// **'Narrate dashes'**
  String get narrateDashes;

  /// No description provided for @narrateColons.
  ///
  /// In en, this message translates to:
  /// **'Narrate colons'**
  String get narrateColons;

  /// No description provided for @narrateParenthesesDescription.
  ///
  /// In en, this message translates to:
  /// **'Say “open paren” and “close paren” around text in parentheses.'**
  String get narrateParenthesesDescription;

  /// No description provided for @settingsAdvancedSection.
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get settingsAdvancedSection;

  /// No description provided for @exportPerformanceDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Export performance diagnostics'**
  String get exportPerformanceDiagnostics;

  /// No description provided for @exportPerformanceDiagnosticsDescription.
  ///
  /// In en, this message translates to:
  /// **'Share private local timing observations for support.'**
  String get exportPerformanceDiagnosticsDescription;

  /// No description provided for @exportPerformanceDiagnosticsError.
  ///
  /// In en, this message translates to:
  /// **'Performance diagnostics could not be exported.'**
  String get exportPerformanceDiagnosticsError;

  /// No description provided for @aboutSection.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get aboutSection;

  /// No description provided for @bundleIdentifierLabel.
  ///
  /// In en, this message translates to:
  /// **'Bundle identifier'**
  String get bundleIdentifierLabel;

  /// No description provided for @platformLabel.
  ///
  /// In en, this message translates to:
  /// **'Platform'**
  String get platformLabel;

  /// No description provided for @readerPrefsFooter.
  ///
  /// In en, this message translates to:
  /// **'These preferences apply to every book in your library.'**
  String get readerPrefsFooter;

  /// No description provided for @nOfSteps.
  ///
  /// In en, this message translates to:
  /// **'{n} of {total}'**
  String nOfSteps(int n, int total);

  /// No description provided for @sortLastPlayed.
  ///
  /// In en, this message translates to:
  /// **'Recently read or played'**
  String get sortLastPlayed;

  /// No description provided for @sortLastOpened.
  ///
  /// In en, this message translates to:
  /// **'Last opened'**
  String get sortLastOpened;

  /// No description provided for @sortTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get sortTitle;

  /// No description provided for @sortDateAdded.
  ///
  /// In en, this message translates to:
  /// **'Date added'**
  String get sortDateAdded;

  /// No description provided for @libraryEmptyDesc.
  ///
  /// In en, this message translates to:
  /// **'Tap + to import an EPUB or PDF, or share one from another app.'**
  String get libraryEmptyDesc;

  /// No description provided for @offlineReady.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offlineReady;

  /// No description provided for @cachingLabel.
  ///
  /// In en, this message translates to:
  /// **'Caching'**
  String get cachingLabel;

  /// No description provided for @removeFromLibrary.
  ///
  /// In en, this message translates to:
  /// **'Remove book'**
  String get removeFromLibrary;

  /// No description provided for @chooseBackupFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose backup folder'**
  String get chooseBackupFolder;

  /// No description provided for @backUpNow.
  ///
  /// In en, this message translates to:
  /// **'Back up now'**
  String get backUpNow;

  /// No description provided for @desktopBackupSaved.
  ///
  /// In en, this message translates to:
  /// **'Backup saved.'**
  String get desktopBackupSaved;

  /// No description provided for @restoreFromBackup.
  ///
  /// In en, this message translates to:
  /// **'Restore from backup'**
  String get restoreFromBackup;

  /// No description provided for @desktopRestoreDone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 book restored.} other{{count} books restored.}}'**
  String desktopRestoreDone(int count);

  /// No description provided for @desktopRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not restore the backup. Choose an EpubToMp3 backup archive.'**
  String get desktopRestoreFailed;

  /// No description provided for @desktopBackupFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the backup. Check the folder and book files.'**
  String get desktopBackupFailed;

  /// No description provided for @libraryExcludeFromBackup.
  ///
  /// In en, this message translates to:
  /// **'Don\'t include in backup'**
  String get libraryExcludeFromBackup;

  /// No description provided for @libraryIncludeInBackup.
  ///
  /// In en, this message translates to:
  /// **'Include in backup'**
  String get libraryIncludeInBackup;

  /// No description provided for @libraryBackupChangeFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not change this book\'s backup setting.'**
  String get libraryBackupChangeFailed;

  /// No description provided for @libraryDownloadWholeBook.
  ///
  /// In en, this message translates to:
  /// **'Download entire book'**
  String get libraryDownloadWholeBook;

  /// No description provided for @readerMoreOptions.
  ///
  /// In en, this message translates to:
  /// **'More reader options'**
  String get readerMoreOptions;

  /// No description provided for @conversionFailed.
  ///
  /// In en, this message translates to:
  /// **'Conversion failed'**
  String get conversionFailed;

  /// No description provided for @bookLanguageUncertain.
  ///
  /// In en, this message translates to:
  /// **'The book\'s language could not be detected. Choose its language in Convert and try again.'**
  String get bookLanguageUncertain;

  /// No description provided for @downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get downloading;

  /// No description provided for @downloadComplete.
  ///
  /// In en, this message translates to:
  /// **'Download complete'**
  String get downloadComplete;

  /// No description provided for @chaptersConverted.
  ///
  /// In en, this message translates to:
  /// **'{n} of {total} chapters'**
  String chaptersConverted(int n, int total);

  /// No description provided for @drmFootnote.
  ///
  /// In en, this message translates to:
  /// **'DRM-protected books (e.g. from Google Play or Kindle) cannot be opened.'**
  String get drmFootnote;

  /// No description provided for @saveForOffline.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveForOffline;

  /// No description provided for @searchInBook.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get searchInBook;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get noResults;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @searchResultsCapped.
  ///
  /// In en, this message translates to:
  /// **'Showing first 100 results'**
  String get searchResultsCapped;

  /// No description provided for @libraryColumns.
  ///
  /// In en, this message translates to:
  /// **'Columns'**
  String get libraryColumns;

  /// No description provided for @bookLanguageTitle.
  ///
  /// In en, this message translates to:
  /// **'Book language'**
  String get bookLanguageTitle;

  /// No description provided for @bookLanguageAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic detection'**
  String get bookLanguageAutomatic;

  /// No description provided for @bookLanguageHelp.
  ///
  /// In en, this message translates to:
  /// **'This choice applies to this book or passage. Choose Automatic detection to remove your correction.'**
  String get bookLanguageHelp;

  /// No description provided for @bookLanguageInconclusive.
  ///
  /// In en, this message translates to:
  /// **'The language could not be identified after analyzing additional passages. Choose the language for this book or passage.'**
  String get bookLanguageInconclusive;

  /// No description provided for @bookLanguageMenu.
  ///
  /// In en, this message translates to:
  /// **'Book language'**
  String get bookLanguageMenu;

  /// No description provided for @bookLanguageAnalyzing.
  ///
  /// In en, this message translates to:
  /// **'Analyzing the book…'**
  String get bookLanguageAnalyzing;

  /// No description provided for @bookLanguageSummaryMain.
  ///
  /// In en, this message translates to:
  /// **'{language} {percent}%'**
  String bookLanguageSummaryMain(String language, int percent);

  /// No description provided for @bookLanguageSummaryMainOnly.
  ///
  /// In en, this message translates to:
  /// **'{language}'**
  String bookLanguageSummaryMainOnly(String language);

  /// No description provided for @bookLanguageSummaryWritten.
  ///
  /// In en, this message translates to:
  /// **'Also written in {languages}'**
  String bookLanguageSummaryWritten(String languages);

  /// No description provided for @bookLanguageSummaryQuoted.
  ///
  /// In en, this message translates to:
  /// **'Quotes in {languages}'**
  String bookLanguageSummaryQuoted(String languages);

  /// No description provided for @bookLanguageConflict.
  ///
  /// In en, this message translates to:
  /// **'The file says {declared}; the text is {detected}.'**
  String bookLanguageConflict(String declared, String detected);

  /// No description provided for @bookLanguageDetectedSection.
  ///
  /// In en, this message translates to:
  /// **'In this book'**
  String get bookLanguageDetectedSection;

  /// No description provided for @sortLibrary.
  ///
  /// In en, this message translates to:
  /// **'Sort library'**
  String get sortLibrary;

  /// No description provided for @playbackPosition.
  ///
  /// In en, this message translates to:
  /// **'Playback position'**
  String get playbackPosition;

  /// No description provided for @playbackSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get playbackSpeed;

  /// No description provided for @playerPreviousChapter.
  ///
  /// In en, this message translates to:
  /// **'Previous chapter'**
  String get playerPreviousChapter;

  /// No description provided for @playerNextChapter.
  ///
  /// In en, this message translates to:
  /// **'Next chapter'**
  String get playerNextChapter;

  /// No description provided for @sleepTimer.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer'**
  String get sleepTimer;

  /// No description provided for @sleepTimerOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get sleepTimerOff;

  /// No description provided for @sleepTimerMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} minutes'**
  String sleepTimerMinutes(int minutes);

  /// No description provided for @sleepTimerHour.
  ///
  /// In en, this message translates to:
  /// **'1 hour'**
  String get sleepTimerHour;

  /// No description provided for @albumArt.
  ///
  /// In en, this message translates to:
  /// **'Album art'**
  String get albumArt;

  /// No description provided for @closePlayer.
  ///
  /// In en, this message translates to:
  /// **'Close player'**
  String get closePlayer;

  /// No description provided for @tableOfContents.
  ///
  /// In en, this message translates to:
  /// **'Contents'**
  String get tableOfContents;

  /// No description provided for @allFilter.
  ///
  /// In en, this message translates to:
  /// **'All books'**
  String get allFilter;

  /// No description provided for @searchLibrary.
  ///
  /// In en, this message translates to:
  /// **'Search library'**
  String get searchLibrary;

  /// No description provided for @addNoteHint.
  ///
  /// In en, this message translates to:
  /// **'Add a note…'**
  String get addNoteHint;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @addBookmark.
  ///
  /// In en, this message translates to:
  /// **'Add bookmark'**
  String get addBookmark;

  /// No description provided for @bookmarkAdded.
  ///
  /// In en, this message translates to:
  /// **'Bookmark added'**
  String get bookmarkAdded;

  /// No description provided for @sizeLabel.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get sizeLabel;

  /// No description provided for @noContentAvailable.
  ///
  /// In en, this message translates to:
  /// **'No content available'**
  String get noContentAvailable;

  /// No description provided for @errorWithMessage.
  ///
  /// In en, this message translates to:
  /// **'Error: {message}'**
  String errorWithMessage(String message);

  /// No description provided for @platformAndroid.
  ///
  /// In en, this message translates to:
  /// **'Android'**
  String get platformAndroid;

  /// No description provided for @off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get off;

  /// No description provided for @ttsPrimaryNarration.
  ///
  /// In en, this message translates to:
  /// **'Voice engine'**
  String get ttsPrimaryNarration;

  /// No description provided for @ttsSecondaryNarration.
  ///
  /// In en, this message translates to:
  /// **'Secondary voice'**
  String get ttsSecondaryNarration;

  /// No description provided for @ttsFaberOffline.
  ///
  /// In en, this message translates to:
  /// **'Faber medium · Offline'**
  String get ttsFaberOffline;

  /// No description provided for @ttsAutomaticPiper.
  ///
  /// In en, this message translates to:
  /// **'Piper · Book language'**
  String get ttsAutomaticPiper;

  /// No description provided for @ttsDetectLanguage.
  ///
  /// In en, this message translates to:
  /// **'Detect from book'**
  String get ttsDetectLanguage;

  /// No description provided for @ttsEdgeOnline.
  ///
  /// In en, this message translates to:
  /// **'Edge · Online'**
  String get ttsEdgeOnline;

  /// No description provided for @ttsNoSecondary.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get ttsNoSecondary;

  /// No description provided for @ttsSystemOffline.
  ///
  /// In en, this message translates to:
  /// **'System voice · Offline fallback'**
  String get ttsSystemOffline;

  /// No description provided for @ttsUseRecommendedDefaults.
  ///
  /// In en, this message translates to:
  /// **'Use book-language Piper with system voice fallback'**
  String get ttsUseRecommendedDefaults;

  /// No description provided for @ttsAllowOnlineSecondary.
  ///
  /// In en, this message translates to:
  /// **'Allow online fallback'**
  String get ttsAllowOnlineSecondary;

  /// No description provided for @ttsOnlineSecondaryDescription.
  ///
  /// In en, this message translates to:
  /// **'Send failed segments to Edge only when enabled. Edge uses an unofficial Microsoft endpoint that may stop working; Microsoft\'s terms apply.'**
  String get ttsOnlineSecondaryDescription;

  /// No description provided for @ttsAutomaticSystemFallback.
  ///
  /// In en, this message translates to:
  /// **'Automatic system voice fallback'**
  String get ttsAutomaticSystemFallback;

  /// No description provided for @ttsAutomaticSystemFallbackDescription.
  ///
  /// In en, this message translates to:
  /// **'If selected voices fail, try an installed system voice. Turn off to use only your selected voices.'**
  String get ttsAutomaticSystemFallbackDescription;

  /// No description provided for @ttsFootnoteNarration.
  ///
  /// In en, this message translates to:
  /// **'Read footnotes in the text'**
  String get ttsFootnoteNarration;

  /// No description provided for @ttsFootnoteNarrationDescription.
  ///
  /// In en, this message translates to:
  /// **'Each note is read where it is referenced, between \"Footnote N\" markers. Turn off to skip the notes.'**
  String get ttsFootnoteNarrationDescription;

  /// No description provided for @ttsEngineSystem.
  ///
  /// In en, this message translates to:
  /// **'System voice'**
  String get ttsEngineSystem;

  /// No description provided for @ttsEnginePiper.
  ///
  /// In en, this message translates to:
  /// **'Piper'**
  String get ttsEnginePiper;

  /// No description provided for @ttsEngineEdge.
  ///
  /// In en, this message translates to:
  /// **'Edge (online)'**
  String get ttsEngineEdge;

  /// No description provided for @ttsVoiceBookLanguage.
  ///
  /// In en, this message translates to:
  /// **'Book language'**
  String get ttsVoiceBookLanguage;

  /// No description provided for @ttsVoiceSystem.
  ///
  /// In en, this message translates to:
  /// **'Installed system voice'**
  String get ttsVoiceSystem;

  /// No description provided for @ttsVoiceEdge.
  ///
  /// In en, this message translates to:
  /// **'Online speech'**
  String get ttsVoiceEdge;

  /// No description provided for @ttsUsePreferences.
  ///
  /// In en, this message translates to:
  /// **'Use preferences'**
  String get ttsUsePreferences;

  /// No description provided for @ttsAllowJobSecondary.
  ///
  /// In en, this message translates to:
  /// **'Allow configured secondary for this conversion'**
  String get ttsAllowJobSecondary;

  /// No description provided for @manualChapterProgress.
  ///
  /// In en, this message translates to:
  /// **'Chapters: {completed} of {total}'**
  String manualChapterProgress(int completed, int total);

  /// No description provided for @manualPlayChapter.
  ///
  /// In en, this message translates to:
  /// **'Play chapter {number}'**
  String manualPlayChapter(int number);

  /// No description provided for @manualCurrentChapter.
  ///
  /// In en, this message translates to:
  /// **'Converting chapter {number}'**
  String manualCurrentChapter(int number);

  /// No description provided for @activeVoice.
  ///
  /// In en, this message translates to:
  /// **'Active voice: {name}'**
  String activeVoice(String name);

  /// No description provided for @activeVoiceSystem.
  ///
  /// In en, this message translates to:
  /// **'Active voice: {name} (system voice)'**
  String activeVoiceSystem(String name);

  /// No description provided for @ttsActualVoices.
  ///
  /// In en, this message translates to:
  /// **'Used voice: {voices}'**
  String ttsActualVoices(String voices);

  /// No description provided for @ttsSecondaryUsedNotice.
  ///
  /// In en, this message translates to:
  /// **'Using the secondary voice. The primary voice will be retried periodically.'**
  String get ttsSecondaryUsedNotice;

  /// No description provided for @platformVoiceNotice.
  ///
  /// In en, this message translates to:
  /// **'Using the system voice for this segment.'**
  String get platformVoiceNotice;

  /// No description provided for @platformVoiceNoticeEngine.
  ///
  /// In en, this message translates to:
  /// **'Using the system voice ({engine}) for this segment.'**
  String platformVoiceNoticeEngine(String engine);

  /// No description provided for @localAudioStorage.
  ///
  /// In en, this message translates to:
  /// **'Local audio downloads'**
  String get localAudioStorage;

  /// No description provided for @localAudioStorageHint.
  ///
  /// In en, this message translates to:
  /// **'Downloaded and listened audio is kept until you remove it.'**
  String get localAudioStorageHint;

  /// No description provided for @removeAudioTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove downloaded audio?'**
  String get removeAudioTitle;

  /// No description provided for @removeAudioMessage.
  ///
  /// In en, this message translates to:
  /// **'The book, reading position and annotations will be kept.'**
  String get removeAudioMessage;

  /// No description provided for @originalTypography.
  ///
  /// In en, this message translates to:
  /// **'Original book typography'**
  String get originalTypography;

  /// No description provided for @seekForwardInterval.
  ///
  /// In en, this message translates to:
  /// **'Skip forward'**
  String get seekForwardInterval;

  /// No description provided for @seekBackwardInterval.
  ///
  /// In en, this message translates to:
  /// **'Skip backward'**
  String get seekBackwardInterval;

  /// No description provided for @remoteButtonModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Next and previous buttons'**
  String get remoteButtonModeTitle;

  /// No description provided for @remoteButtonModeDescription.
  ///
  /// In en, this message translates to:
  /// **'What the buttons of your car, headphones and lock screen do.'**
  String get remoteButtonModeDescription;

  /// No description provided for @remoteButtonModeChapter.
  ///
  /// In en, this message translates to:
  /// **'Chapter'**
  String get remoteButtonModeChapter;

  /// No description provided for @remoteButtonModeSeconds.
  ///
  /// In en, this message translates to:
  /// **'Skip seconds'**
  String get remoteButtonModeSeconds;

  /// No description provided for @resumeRewindShort.
  ///
  /// In en, this message translates to:
  /// **'Rewind after a short pause'**
  String get resumeRewindShort;

  /// No description provided for @resumeRewindLong.
  ///
  /// In en, this message translates to:
  /// **'Rewind after a long pause'**
  String get resumeRewindLong;

  /// No description provided for @resumeRewindOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get resumeRewindOff;

  /// No description provided for @resumeRewindFooter.
  ///
  /// In en, this message translates to:
  /// **'When you resume a book you paused for under 5 minutes (brief), 5 minutes or more (short) or 1 day or more (long), it goes back this much, never past the start of the chapter. A brief pause does not rewind after you move to another place. Each book keeps its own pause time and can use its own values from the reader settings.'**
  String get resumeRewindFooter;

  /// No description provided for @resumeRewindMicro.
  ///
  /// In en, this message translates to:
  /// **'Rewind after a brief pause'**
  String get resumeRewindMicro;

  /// No description provided for @readerResumeRewindDefault.
  ///
  /// In en, this message translates to:
  /// **'Use default ({value})'**
  String readerResumeRewindDefault(String value);

  /// No description provided for @fallbackChapterName.
  ///
  /// In en, this message translates to:
  /// **'Chapter {number}'**
  String fallbackChapterName(int number);

  /// No description provided for @ttsManualModelUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not prepare this narration model.'**
  String get ttsManualModelUnavailable;

  /// No description provided for @readerBookVoiceTitle.
  ///
  /// In en, this message translates to:
  /// **'Voice for this book'**
  String get readerBookVoiceTitle;

  /// No description provided for @readerNarrationModel.
  ///
  /// In en, this message translates to:
  /// **'Narration model'**
  String get readerNarrationModel;

  /// No description provided for @readerFootnotes.
  ///
  /// In en, this message translates to:
  /// **'Footnotes'**
  String get readerFootnotes;

  /// No description provided for @readerFootnotesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No footnotes in this chapter.'**
  String get readerFootnotesEmpty;

  /// No description provided for @openReaderAtPlayback.
  ///
  /// In en, this message translates to:
  /// **'Open reader at playback position'**
  String get openReaderAtPlayback;

  /// No description provided for @backToFollowing.
  ///
  /// In en, this message translates to:
  /// **'Back to following'**
  String get backToFollowing;

  /// No description provided for @goToNarratedPage.
  ///
  /// In en, this message translates to:
  /// **'Go to reading'**
  String get goToNarratedPage;

  /// No description provided for @readerAppearance.
  ///
  /// In en, this message translates to:
  /// **'Reader settings'**
  String get readerAppearance;

  /// No description provided for @readerPlayFromHere.
  ///
  /// In en, this message translates to:
  /// **'Play from here'**
  String get readerPlayFromHere;

  /// No description provided for @pdfAudioUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Audio is unavailable for this text.'**
  String get pdfAudioUnavailable;

  /// No description provided for @errorPdfOcrRequired.
  ///
  /// In en, this message translates to:
  /// **'This PDF has no selectable text on any page (it looks scanned). It cannot be narrated until that text is recognized (OCR).'**
  String get errorPdfOcrRequired;

  /// No description provided for @pdfPagesSkipped.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{We skipped 1 PDF page without selectable text (cover, image, or blank page). We narrate the rest of the book.} other{We skipped {count} PDF pages without selectable text (cover, images, or blank pages). We narrate the rest of the book.}}'**
  String pdfPagesSkipped(num count);

  /// No description provided for @errorNoReadableText.
  ///
  /// In en, this message translates to:
  /// **'No readable text could be extracted from this book.'**
  String get errorNoReadableText;

  /// No description provided for @errorEngineUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The speech converter is unavailable. Please reinstall the app or try again.'**
  String get errorEngineUnavailable;

  /// No description provided for @errorModelMissing.
  ///
  /// In en, this message translates to:
  /// **'The selected narration model is not installed. Install it in Settings.'**
  String get errorModelMissing;

  /// No description provided for @errorNoOfflineVoice.
  ///
  /// In en, this message translates to:
  /// **'No offline voice for this book\'s language is installed on this device. Install a voice model in Settings, or add an offline system voice.'**
  String get errorNoOfflineVoice;

  /// No description provided for @errorModelLanguage.
  ///
  /// In en, this message translates to:
  /// **'This model does not support the language of this book. Choose a compatible model.'**
  String get errorModelLanguage;

  /// No description provided for @errorUnsupportedEngine.
  ///
  /// In en, this message translates to:
  /// **'The selected speech engine is not supported.'**
  String get errorUnsupportedEngine;

  /// No description provided for @errorSpeechTimeout.
  ///
  /// In en, this message translates to:
  /// **'The voice took too long to respond. Please try again.'**
  String get errorSpeechTimeout;

  /// No description provided for @errorNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not connect. Check your connection and try again.'**
  String get errorNetwork;

  /// No description provided for @errorRateLimited.
  ///
  /// In en, this message translates to:
  /// **'The voice service is busy. Please try again in a moment.'**
  String get errorRateLimited;

  /// No description provided for @errorInputUnreadable.
  ///
  /// In en, this message translates to:
  /// **'This book could not be read. The file may be damaged.'**
  String get errorInputUnreadable;

  /// No description provided for @errorUnsupportedInput.
  ///
  /// In en, this message translates to:
  /// **'This kind of file is not supported.'**
  String get errorUnsupportedInput;

  /// No description provided for @errorConversionGeneric.
  ///
  /// In en, this message translates to:
  /// **'The book could not be converted to audio. Please try again. Technical details are available in the logs.'**
  String get errorConversionGeneric;

  /// No description provided for @errorEdgeConsentRequired.
  ///
  /// In en, this message translates to:
  /// **'Online Edge voices need your permission. Turn on “Allow online fallback” in Settings, or choose a local voice, and try again.'**
  String get errorEdgeConsentRequired;

  /// No description provided for @modelsTitle.
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get modelsTitle;

  /// No description provided for @readerVoiceModels.
  ///
  /// In en, this message translates to:
  /// **'Voice models'**
  String get readerVoiceModels;

  /// No description provided for @modelsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose the narration for each book language'**
  String get modelsSubtitle;

  /// No description provided for @modelsLanguagesTitle.
  ///
  /// In en, this message translates to:
  /// **'Languages'**
  String get modelsLanguagesTitle;

  /// No description provided for @modelsSystemLanguages.
  ///
  /// In en, this message translates to:
  /// **'System languages'**
  String get modelsSystemLanguages;

  /// No description provided for @modelsPopularLanguages.
  ///
  /// In en, this message translates to:
  /// **'Most popular'**
  String get modelsPopularLanguages;

  /// No description provided for @modelsOtherLanguages.
  ///
  /// In en, this message translates to:
  /// **'All languages'**
  String get modelsOtherLanguages;

  /// No description provided for @modelsSystemSection.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get modelsSystemSection;

  /// No description provided for @modelsSystemVoice.
  ///
  /// In en, this message translates to:
  /// **'System voice'**
  String get modelsSystemVoice;

  /// No description provided for @modelsPiperSection.
  ///
  /// In en, this message translates to:
  /// **'Piper (on this device)'**
  String get modelsPiperSection;

  /// No description provided for @modelsEdgeSection.
  ///
  /// In en, this message translates to:
  /// **'Edge (online)'**
  String get modelsEdgeSection;

  /// No description provided for @modelsVoiceForEachLanguage.
  ///
  /// In en, this message translates to:
  /// **'Voice for each language'**
  String get modelsVoiceForEachLanguage;

  /// No description provided for @modelsAllLanguages.
  ///
  /// In en, this message translates to:
  /// **'All languages'**
  String get modelsAllLanguages;

  /// No description provided for @modelsNeedsVoice.
  ///
  /// In en, this message translates to:
  /// **'A book in your library needs a voice for this language'**
  String get modelsNeedsVoice;

  /// No description provided for @modelsRootNoVoice.
  ///
  /// In en, this message translates to:
  /// **'No voice installed'**
  String get modelsRootNoVoice;

  /// No description provided for @modelsRootSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get modelsRootSystem;

  /// No description provided for @modelLicenceUnknown.
  ///
  /// In en, this message translates to:
  /// **'Licence unknown'**
  String get modelLicenceUnknown;

  /// No description provided for @modelLicencePartial.
  ///
  /// In en, this message translates to:
  /// **'Dataset licence {licence} (partial evidence)'**
  String modelLicencePartial(String licence);

  /// No description provided for @modelLicenceCreatorDeclared.
  ///
  /// In en, this message translates to:
  /// **'Model licence {licence} (declared by creator)'**
  String modelLicenceCreatorDeclared(String licence);

  /// No description provided for @modelsSizeMb.
  ///
  /// In en, this message translates to:
  /// **'{size} MB'**
  String modelsSizeMb(int size);

  /// No description provided for @modelsAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get modelsAutomatic;

  /// No description provided for @modelsAutomaticDesc.
  ///
  /// In en, this message translates to:
  /// **'Uses the best installed model for the book'**
  String get modelsAutomaticDesc;

  /// No description provided for @modelsLocalSection.
  ///
  /// In en, this message translates to:
  /// **'On this device'**
  String get modelsLocalSection;

  /// No description provided for @modelsOnlineSection.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get modelsOnlineSection;

  /// No description provided for @modelsOnlineNeedsConsent.
  ///
  /// In en, this message translates to:
  /// **'Turn on “Allow online fallback” in Settings to use online voices'**
  String get modelsOnlineNeedsConsent;

  /// No description provided for @voiceSampleTooltip.
  ///
  /// In en, this message translates to:
  /// **'Hear voice sample'**
  String get voiceSampleTooltip;

  /// No description provided for @voiceSamplePreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing a short sample with the installed voice…'**
  String get voiceSamplePreparing;

  /// No description provided for @voiceSampleStop.
  ///
  /// In en, this message translates to:
  /// **'Stop sample'**
  String get voiceSampleStop;

  /// No description provided for @voiceSampleFailed.
  ///
  /// In en, this message translates to:
  /// **'The sample could not be played.'**
  String get voiceSampleFailed;

  /// No description provided for @modelsNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'Tap to download and use'**
  String get modelsNotInstalled;

  /// No description provided for @modelsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No models are available for this device'**
  String get modelsEmpty;

  /// No description provided for @modelsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The model list could not be loaded'**
  String get modelsLoadFailed;

  /// No description provided for @modelsRowSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 model} other{{count} models}}'**
  String modelsRowSubtitle(int count);

  /// No description provided for @modelsMissingTitle.
  ///
  /// In en, this message translates to:
  /// **'No narration model for {language}'**
  String modelsMissingTitle(String language);

  /// No description provided for @modelsMissingBody.
  ///
  /// In en, this message translates to:
  /// **'Install a narration model for this language, then try again.'**
  String get modelsMissingBody;

  /// No description provided for @modelsMissingAction.
  ///
  /// In en, this message translates to:
  /// **'Open Models'**
  String get modelsMissingAction;

  /// No description provided for @bookLanguagesMissingModels.
  ///
  /// In en, this message translates to:
  /// **'This book also has passages in {languages}. No voice is installed for them, so they are read with the main voice.'**
  String bookLanguagesMissingModels(String languages);

  /// No description provided for @convertChooseFile.
  ///
  /// In en, this message translates to:
  /// **'Choose EPUB or PDF'**
  String get convertChooseFile;

  /// No description provided for @convertEngine.
  ///
  /// In en, this message translates to:
  /// **'Engine'**
  String get convertEngine;

  /// No description provided for @convertVoice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get convertVoice;

  /// No description provided for @convertLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get convertLanguage;

  /// No description provided for @convertLanguageOptional.
  ///
  /// In en, this message translates to:
  /// **'Language code (e.g. en, pt) — optional'**
  String get convertLanguageOptional;

  /// No description provided for @convertLanguagePortuguese.
  ///
  /// In en, this message translates to:
  /// **'Portuguese'**
  String get convertLanguagePortuguese;

  /// No description provided for @convertLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get convertLanguageEnglish;

  /// No description provided for @convertLanguageSpanish.
  ///
  /// In en, this message translates to:
  /// **'Spanish'**
  String get convertLanguageSpanish;

  /// No description provided for @convertChapterRange.
  ///
  /// In en, this message translates to:
  /// **'Chapter range (e.g. 3-7) — optional'**
  String get convertChapterRange;

  /// No description provided for @convertChapterRangeHelp.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to convert the whole book.'**
  String get convertChapterRangeHelp;

  /// No description provided for @convertChapterPicker.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get convertChapterPicker;

  /// No description provided for @convertChapterPickerAll.
  ///
  /// In en, this message translates to:
  /// **'All chapters'**
  String get convertChapterPickerAll;

  /// No description provided for @convertChapterPickerRange.
  ///
  /// In en, this message translates to:
  /// **'Range'**
  String get convertChapterPickerRange;

  /// No description provided for @convertChapterPickerFrom.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get convertChapterPickerFrom;

  /// No description provided for @convertChapterPickerTo.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get convertChapterPickerTo;

  /// No description provided for @convertChapterPickerFromA11y.
  ///
  /// In en, this message translates to:
  /// **'First chapter'**
  String get convertChapterPickerFromA11y;

  /// No description provided for @convertChapterPickerToA11y.
  ///
  /// In en, this message translates to:
  /// **'Last chapter'**
  String get convertChapterPickerToA11y;

  /// No description provided for @convertChapterPickerNoBook.
  ///
  /// In en, this message translates to:
  /// **'Choose a book to pick its chapters.'**
  String get convertChapterPickerNoBook;

  /// No description provided for @convertOptions.
  ///
  /// In en, this message translates to:
  /// **'Options'**
  String get convertOptions;

  /// No description provided for @convertOptionsManagedLocally.
  ///
  /// In en, this message translates to:
  /// **'Cover and audio processing options are managed by the local converter.'**
  String get convertOptionsManagedLocally;

  /// No description provided for @convertIncludeCover.
  ///
  /// In en, this message translates to:
  /// **'Include cover'**
  String get convertIncludeCover;

  /// No description provided for @convertNormalizeAudio.
  ///
  /// In en, this message translates to:
  /// **'Normalize audio'**
  String get convertNormalizeAudio;

  /// No description provided for @convertClearCache.
  ///
  /// In en, this message translates to:
  /// **'Clear cache before run'**
  String get convertClearCache;

  /// No description provided for @convertForceReprocess.
  ///
  /// In en, this message translates to:
  /// **'Force reprocess'**
  String get convertForceReprocess;

  /// No description provided for @convertStart.
  ///
  /// In en, this message translates to:
  /// **'Start conversion'**
  String get convertStart;

  /// No description provided for @convertHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get convertHistory;

  /// No description provided for @convertAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to queue'**
  String get convertAddToQueue;

  /// No description provided for @convertQueueWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get convertQueueWaiting;

  /// No description provided for @convertQueuePaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get convertQueuePaused;

  /// No description provided for @convertQueueRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get convertQueueRunning;

  /// No description provided for @convertQueueDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get convertQueueDone;

  /// No description provided for @convertQueueFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get convertQueueFailed;

  /// No description provided for @convertQueueCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get convertQueueCancelled;

  /// No description provided for @convertQueuePause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get convertQueuePause;

  /// No description provided for @convertQueueResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get convertQueueResume;

  /// No description provided for @convertQueueReorder.
  ///
  /// In en, this message translates to:
  /// **'Reorder'**
  String get convertQueueReorder;

  /// No description provided for @tocDownloadAll.
  ///
  /// In en, this message translates to:
  /// **'Download for offline'**
  String get tocDownloadAll;

  /// No description provided for @tocCancelDownloads.
  ///
  /// In en, this message translates to:
  /// **'Cancel downloads'**
  String get tocCancelDownloads;

  /// No description provided for @tocRetryFailed.
  ///
  /// In en, this message translates to:
  /// **'Retry failed chapters'**
  String get tocRetryFailed;

  /// No description provided for @tocRemoveDownloads.
  ///
  /// In en, this message translates to:
  /// **'Remove downloads'**
  String get tocRemoveDownloads;

  /// No description provided for @tocRemoveDownloadsMessage.
  ///
  /// In en, this message translates to:
  /// **'All downloaded MP3s of this book will be deleted.'**
  String get tocRemoveDownloadsMessage;

  /// No description provided for @tocDownloaded.
  ///
  /// In en, this message translates to:
  /// **'downloaded'**
  String get tocDownloaded;

  /// No description provided for @tocAudioPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing audio'**
  String get tocAudioPreparing;

  /// No description provided for @tocDownloadChapter.
  ///
  /// In en, this message translates to:
  /// **'Download chapter'**
  String get tocDownloadChapter;

  /// No description provided for @tocRemoveDownload.
  ///
  /// In en, this message translates to:
  /// **'Remove download'**
  String get tocRemoveDownload;

  /// No description provided for @tocRemoveDownloadMessage.
  ///
  /// In en, this message translates to:
  /// **'Remove the downloaded MP3 for \"{chapter}\"? You can download it again later.'**
  String tocRemoveDownloadMessage(String chapter);

  /// No description provided for @tocDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get tocDownloadFailed;

  /// No description provided for @tocAudioReady.
  ///
  /// In en, this message translates to:
  /// **'Audio ready'**
  String get tocAudioReady;

  /// No description provided for @tocAudioConverting.
  ///
  /// In en, this message translates to:
  /// **'Converting audio'**
  String get tocAudioConverting;

  /// No description provided for @tocAudioFailed.
  ///
  /// In en, this message translates to:
  /// **'Audio failed'**
  String get tocAudioFailed;

  /// No description provided for @readerHighlight.
  ///
  /// In en, this message translates to:
  /// **'Highlight'**
  String get readerHighlight;

  /// No description provided for @readerAddNote.
  ///
  /// In en, this message translates to:
  /// **'Add Note'**
  String get readerAddNote;

  /// No description provided for @readerRemoveHighlight.
  ///
  /// In en, this message translates to:
  /// **'Remove highlight'**
  String get readerRemoveHighlight;

  /// No description provided for @readerPassageLanguage.
  ///
  /// In en, this message translates to:
  /// **'Passage language'**
  String get readerPassageLanguage;

  /// No description provided for @libraryMetaProgress.
  ///
  /// In en, this message translates to:
  /// **'{percent}% · ch. {current} of {total}'**
  String libraryMetaProgress(int percent, int current, int total);

  /// No description provided for @libraryMetaPageProgress.
  ///
  /// In en, this message translates to:
  /// **'{percent}% · p. {current} of {total}'**
  String libraryMetaPageProgress(int percent, int current, int total);

  /// No description provided for @libraryMetaAudioNone.
  ///
  /// In en, this message translates to:
  /// **'Not converted'**
  String get libraryMetaAudioNone;

  /// No description provided for @libraryMetaAudioPartial.
  ///
  /// In en, this message translates to:
  /// **'Audio {done} of {total}'**
  String libraryMetaAudioPartial(int done, int total);

  /// No description provided for @libraryMetaAudioComplete.
  ///
  /// In en, this message translates to:
  /// **'Complete audio'**
  String get libraryMetaAudioComplete;

  /// No description provided for @libraryMetaPages.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 page} other{{count} pages}}'**
  String libraryMetaPages(int count);

  /// No description provided for @libraryMetaChapters.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 chapter} other{{count} chapters}}'**
  String libraryMetaChapters(int count);

  /// No description provided for @libraryMetaAdded.
  ///
  /// In en, this message translates to:
  /// **'Added {date}'**
  String libraryMetaAdded(String date);

  /// No description provided for @libraryMetaLastRead.
  ///
  /// In en, this message translates to:
  /// **'Read {date}'**
  String libraryMetaLastRead(String date);

  /// No description provided for @silenceTrimLabel.
  ///
  /// In en, this message translates to:
  /// **'Silence trimming'**
  String get silenceTrimLabel;

  /// No description provided for @silenceTrimDescription.
  ///
  /// In en, this message translates to:
  /// **'Shorter pauses in new audio. Existing audio changes only when converted again. Titles and chapter ends keep their pauses.'**
  String get silenceTrimDescription;

  /// No description provided for @silenceTrimOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get silenceTrimOff;

  /// No description provided for @silenceTrimLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get silenceTrimLight;

  /// No description provided for @silenceTrimMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get silenceTrimMedium;

  /// No description provided for @silenceTrimStrong.
  ///
  /// In en, this message translates to:
  /// **'Strong'**
  String get silenceTrimStrong;

  /// No description provided for @chapterRename.
  ///
  /// In en, this message translates to:
  /// **'Rename chapter'**
  String get chapterRename;

  /// No description provided for @chapterRenameReset.
  ///
  /// In en, this message translates to:
  /// **'Use automatic name'**
  String get chapterRenameReset;

  /// No description provided for @chapterRenameSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get chapterRenameSave;

  /// No description provided for @resumeChoiceTitle.
  ///
  /// In en, this message translates to:
  /// **'Continue from where?'**
  String get resumeChoiceTitle;

  /// No description provided for @resumeChoiceMessage.
  ///
  /// In en, this message translates to:
  /// **'You are in chapter {reader}. The audio stopped in chapter {audio} ({time}).'**
  String resumeChoiceMessage(String reader, String audio, String time);

  /// No description provided for @resumeChoiceFromHere.
  ///
  /// In en, this message translates to:
  /// **'Listen from here (chapter {reader})'**
  String resumeChoiceFromHere(String reader);

  /// No description provided for @resumeChoiceBackToAudio.
  ///
  /// In en, this message translates to:
  /// **'Back to the audio (chapter {audio}, {time})'**
  String resumeChoiceBackToAudio(String audio, String time);

  /// No description provided for @pdfResumeChoiceMessage.
  ///
  /// In en, this message translates to:
  /// **'You are on page {reader}. The audio stopped on page {audio} ({time}).'**
  String pdfResumeChoiceMessage(String reader, String audio, String time);

  /// No description provided for @pdfResumeChoiceFromHere.
  ///
  /// In en, this message translates to:
  /// **'Listen from here (page {reader})'**
  String pdfResumeChoiceFromHere(String reader);

  /// No description provided for @pdfResumeChoiceBackToAudio.
  ///
  /// In en, this message translates to:
  /// **'Back to the audio (page {audio}, {time})'**
  String pdfResumeChoiceBackToAudio(String audio, String time);

  /// No description provided for @manualAddToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Add to library'**
  String get manualAddToLibrary;

  /// No description provided for @manualAddedToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Added to the library with its audio.'**
  String get manualAddedToLibrary;

  /// No description provided for @manualExportAudio.
  ///
  /// In en, this message translates to:
  /// **'Export audio'**
  String get manualExportAudio;

  /// No description provided for @manualExportOneFile.
  ///
  /// In en, this message translates to:
  /// **'One file for the whole book'**
  String get manualExportOneFile;

  /// No description provided for @manualExportPerChapter.
  ///
  /// In en, this message translates to:
  /// **'One file per chapter (NN - title)'**
  String get manualExportPerChapter;

  /// No description provided for @manualExportNeedsPiper.
  ///
  /// In en, this message translates to:
  /// **'MP3 export needs the Piper voice. This audio was not narrated with Piper.'**
  String get manualExportNeedsPiper;

  /// No description provided for @manualExportChooseFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get manualExportChooseFolder;

  /// No description provided for @manualExportDone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file exported.} other{{count} files exported.}}'**
  String manualExportDone(int count);

  /// No description provided for @manualExportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not export the audio.'**
  String get manualExportFailed;

  /// No description provided for @readerLinkUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This link has no destination in the book.'**
  String get readerLinkUnavailable;

  /// No description provided for @readerLinkGoToPosition.
  ///
  /// In en, this message translates to:
  /// **'Go to position'**
  String get readerLinkGoToPosition;

  /// No description provided for @ocrRecognizingPage.
  ///
  /// In en, this message translates to:
  /// **'Recognizing text: page {page} of {total}'**
  String ocrRecognizingPage(int page, int total);

  /// No description provided for @storageTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get storageTotal;

  /// No description provided for @noDownloadedBooks.
  ///
  /// In en, this message translates to:
  /// **'No downloaded books'**
  String get noDownloadedBooks;

  /// No description provided for @clearAllDownloads.
  ///
  /// In en, this message translates to:
  /// **'Clear all book downloads'**
  String get clearAllDownloads;

  /// No description provided for @clearAllDownloadsConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear all downloads?'**
  String get clearAllDownloadsConfirmTitle;

  /// No description provided for @clearAllDownloadsConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'All offline MP3s and generated chapter audio caches will be deleted.'**
  String get clearAllDownloadsConfirmMessage;

  /// No description provided for @removeBookDownloadConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'Downloaded audio for {title} will be removed from this device.'**
  String removeBookDownloadConfirmMessage(String title);

  /// No description provided for @storageUnrecognizedAudioMessage.
  ///
  /// In en, this message translates to:
  /// **'Audio that could not be safely identified was preserved. Folders preserved: {count}.'**
  String storageUnrecognizedAudioMessage(int count);

  /// No description provided for @playerRemaining.
  ///
  /// In en, this message translates to:
  /// **'{time} remaining'**
  String playerRemaining(String time);

  /// No description provided for @playerPreparingAudio.
  ///
  /// In en, this message translates to:
  /// **'Preparing audio…'**
  String get playerPreparingAudio;

  /// No description provided for @modelInstallPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing download'**
  String get modelInstallPreparing;

  /// No description provided for @modelInstallDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading · {percent}%'**
  String modelInstallDownloading(int percent);

  /// No description provided for @modelInstallDownloadingDetail.
  ///
  /// In en, this message translates to:
  /// **'Downloading · {percent}% · {speed}/s · {eta} left'**
  String modelInstallDownloadingDetail(int percent, String speed, String eta);

  /// No description provided for @modelInstallVerifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying download'**
  String get modelInstallVerifying;

  /// No description provided for @modelInstallPublishing.
  ///
  /// In en, this message translates to:
  /// **'Installing verified model'**
  String get modelInstallPublishing;

  /// No description provided for @modelInstallCompleted.
  ///
  /// In en, this message translates to:
  /// **'Installation completed'**
  String get modelInstallCompleted;

  /// No description provided for @modelInstallCancelled.
  ///
  /// In en, this message translates to:
  /// **'Installation cancelled'**
  String get modelInstallCancelled;

  /// No description provided for @modelInstallFailed.
  ///
  /// In en, this message translates to:
  /// **'Installation failed'**
  String get modelInstallFailed;

  /// No description provided for @modelRemoveConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {model}?'**
  String modelRemoveConfirmTitle(String model);

  /// No description provided for @modelRemoveConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'Only this model\'s installed files will be removed.'**
  String get modelRemoveConfirmMessage;

  /// No description provided for @storageSection.
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get storageSection;

  /// No description provided for @storageUsage.
  ///
  /// In en, this message translates to:
  /// **'Storage used'**
  String get storageUsage;

  /// No description provided for @storageOfflineAudio.
  ///
  /// In en, this message translates to:
  /// **'Downloaded audiobook audio'**
  String get storageOfflineAudio;

  /// No description provided for @storageTemporaryAudio.
  ///
  /// In en, this message translates to:
  /// **'Temporary generated audio'**
  String get storageTemporaryAudio;

  /// No description provided for @storageFooter.
  ///
  /// In en, this message translates to:
  /// **'The bar includes offline MP3s and generated TTS cache. The budget is 2 GB by default.'**
  String get storageFooter;

  /// No description provided for @storageRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh storage usage'**
  String get storageRefresh;

  /// No description provided for @manageDownloads.
  ///
  /// In en, this message translates to:
  /// **'Manage book downloads'**
  String get manageDownloads;

  /// No description provided for @manageDownloadsDescription.
  ///
  /// In en, this message translates to:
  /// **'View or remove downloaded audio by book'**
  String get manageDownloadsDescription;

  /// No description provided for @clearTemporaryAudio.
  ///
  /// In en, this message translates to:
  /// **'Clear temporary generated audio'**
  String get clearTemporaryAudio;

  /// No description provided for @clearTemporaryAudioConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear temporary audio?'**
  String get clearTemporaryAudioConfirmTitle;

  /// No description provided for @clearTemporaryAudioConfirmMessage.
  ///
  /// In en, this message translates to:
  /// **'Generated audio that was not downloaded will be removed. Downloaded audiobook audio will remain.'**
  String get clearTemporaryAudioConfirmMessage;

  /// No description provided for @storageRemovalFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Could not finish removing audio'**
  String get storageRemovalFailedTitle;

  /// No description provided for @storageRemovalFailedMessage.
  ///
  /// In en, this message translates to:
  /// **'Some files may already have been removed. Check storage and permissions, then try again.'**
  String get storageRemovalFailedMessage;

  /// No description provided for @insufficientStorageTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage is full'**
  String get insufficientStorageTitle;

  /// No description provided for @insufficientStorageMessage.
  ///
  /// In en, this message translates to:
  /// **'There is not enough free space to continue creating audio. Manage book downloads to free space; existing downloads will remain until you remove them.'**
  String get insufficientStorageMessage;

  /// No description provided for @playerEstimatedRemaining.
  ///
  /// In en, this message translates to:
  /// **'About {time} remaining'**
  String playerEstimatedRemaining(String time);

  /// No description provided for @playerChapterOf.
  ///
  /// In en, this message translates to:
  /// **'Chapter {current} of {total}'**
  String playerChapterOf(int current, int total);

  /// No description provided for @playerDivergenceListen.
  ///
  /// In en, this message translates to:
  /// **'Listen from this page'**
  String get playerDivergenceListen;

  /// No description provided for @playerDivergenceListenPage.
  ///
  /// In en, this message translates to:
  /// **'Listen from this page (p. {page})'**
  String playerDivergenceListenPage(int page);

  /// No description provided for @playerDivergenceReturn.
  ///
  /// In en, this message translates to:
  /// **'Back to the audio'**
  String get playerDivergenceReturn;

  /// No description provided for @modelStateNotInspected.
  ///
  /// In en, this message translates to:
  /// **'Status not checked'**
  String get modelStateNotInspected;

  /// No description provided for @modelStateNotInstallable.
  ///
  /// In en, this message translates to:
  /// **'Not installable'**
  String get modelStateNotInstallable;

  /// No description provided for @modelStateNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'Not installed'**
  String get modelStateNotInstalled;

  /// No description provided for @modelStateCorrupted.
  ///
  /// In en, this message translates to:
  /// **'Installation corrupted'**
  String get modelStateCorrupted;

  /// No description provided for @modelStateUpdateRequired.
  ///
  /// In en, this message translates to:
  /// **'Update required'**
  String get modelStateUpdateRequired;

  /// No description provided for @modelStateInstalled.
  ///
  /// In en, this message translates to:
  /// **'Installed'**
  String get modelStateInstalled;

  /// No description provided for @modelStateReady.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get modelStateReady;

  /// No description provided for @modelStateUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Runtime unavailable'**
  String get modelStateUnavailable;

  /// No description provided for @modelInstallDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get modelInstallDownloadFailed;

  /// No description provided for @modelInstallVerificationFailed.
  ///
  /// In en, this message translates to:
  /// **'The downloaded model could not be verified'**
  String get modelInstallVerificationFailed;

  /// No description provided for @modelInstallInsufficientSpace.
  ///
  /// In en, this message translates to:
  /// **'Not enough space: {required} required, {available} available'**
  String modelInstallInsufficientSpace(String required, String available);

  /// No description provided for @modelInstallTermsRequired.
  ///
  /// In en, this message translates to:
  /// **'Accept the current model terms before installation.'**
  String get modelInstallTermsRequired;

  /// No description provided for @modelTermsAcceptTitle.
  ///
  /// In en, this message translates to:
  /// **'Accept model terms'**
  String get modelTermsAcceptTitle;

  /// No description provided for @modelTermsAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept terms'**
  String get modelTermsAccept;

  /// No description provided for @modelActionRevokeTerms.
  ///
  /// In en, this message translates to:
  /// **'Revoke terms acceptance'**
  String get modelActionRevokeTerms;

  /// No description provided for @playbackFooter.
  ///
  /// In en, this message translates to:
  /// **'These intervals apply to the mini player, the full player and the system media controls.'**
  String get playbackFooter;

  /// No description provided for @resumePlaybackOnOpenTitle.
  ///
  /// In en, this message translates to:
  /// **'Resume playback when the app opens'**
  String get resumePlaybackOnOpenTitle;

  /// No description provided for @resumePlaybackOnOpenDescription.
  ///
  /// In en, this message translates to:
  /// **'A book you stopped part-way keeps playing from where you left off when you open the app.'**
  String get resumePlaybackOnOpenDescription;

  /// No description provided for @settingsProjectOnGithub.
  ///
  /// In en, this message translates to:
  /// **'Project on GitHub'**
  String get settingsProjectOnGithub;

  /// No description provided for @discoveryLanguageAll.
  ///
  /// In en, this message translates to:
  /// **'All languages'**
  String get discoveryLanguageAll;

  /// No description provided for @discoveryLanguagePt.
  ///
  /// In en, this message translates to:
  /// **'Portuguese'**
  String get discoveryLanguagePt;

  /// No description provided for @discoveryLanguageEn.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get discoveryLanguageEn;

  /// No description provided for @discoveryGutenbergRights.
  ///
  /// In en, this message translates to:
  /// **'Project Gutenberg · Public domain in the U.S. Check the edition’s rights where you live.'**
  String get discoveryGutenbergRights;

  /// No description provided for @discoveryWikisourceRights.
  ///
  /// In en, this message translates to:
  /// **'Wikisource · Public domain or free licence (CC BY-SA).'**
  String get discoveryWikisourceRights;

  /// No description provided for @discoveryBrazilCatalog.
  ///
  /// In en, this message translates to:
  /// **'Brazil · Browse MEC Livros (opens browser)'**
  String get discoveryBrazilCatalog;

  /// No description provided for @discoveryMore.
  ///
  /// In en, this message translates to:
  /// **'More results'**
  String get discoveryMore;

  /// No description provided for @discoverySearching.
  ///
  /// In en, this message translates to:
  /// **'Searching book catalogs…'**
  String get discoverySearching;

  /// No description provided for @discoverySearchFailed.
  ///
  /// In en, this message translates to:
  /// **'Search unavailable. Try again.'**
  String get discoverySearchFailed;

  /// No description provided for @discoverySearchTimedOut.
  ///
  /// In en, this message translates to:
  /// **'The catalog is slow to answer. Try again in a moment.'**
  String get discoverySearchTimedOut;

  /// No description provided for @discoveryGutenbergUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Project Gutenberg search is unavailable. Showing verified editions that match your search.'**
  String get discoveryGutenbergUnavailable;

  /// No description provided for @keepScreenOnTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep screen on'**
  String get keepScreenOnTitle;

  /// No description provided for @keepScreenOnDescription.
  ///
  /// In en, this message translates to:
  /// **'The screen stays on while a book is open in the reader.'**
  String get keepScreenOnDescription;

  /// No description provided for @libraryChangeCover.
  ///
  /// In en, this message translates to:
  /// **'Change cover'**
  String get libraryChangeCover;

  /// No description provided for @coverTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a cover'**
  String get coverTitle;

  /// No description provided for @coverSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Title and author'**
  String get coverSearchHint;

  /// No description provided for @coverSearching.
  ///
  /// In en, this message translates to:
  /// **'Searching for covers…'**
  String get coverSearching;

  /// No description provided for @coverEmpty.
  ///
  /// In en, this message translates to:
  /// **'No covers found. Try another search or choose an image.'**
  String get coverEmpty;

  /// No description provided for @coverOffline.
  ///
  /// In en, this message translates to:
  /// **'You appear to be offline. Covers from the book and your own images still work.'**
  String get coverOffline;

  /// No description provided for @coverUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No covers found, and some sources did not answer. Try again later or choose an image.'**
  String get coverUnavailable;

  /// No description provided for @coverRecommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get coverRecommended;

  /// No description provided for @coverUse.
  ///
  /// In en, this message translates to:
  /// **'Use this cover'**
  String get coverUse;

  /// No description provided for @coverChooseImage.
  ///
  /// In en, this message translates to:
  /// **'Choose image…'**
  String get coverChooseImage;

  /// No description provided for @coverRestore.
  ///
  /// In en, this message translates to:
  /// **'Original cover'**
  String get coverRestore;

  /// No description provided for @coverFailed.
  ///
  /// In en, this message translates to:
  /// **'That image could not be used.'**
  String get coverFailed;

  /// No description provided for @coverFromBook.
  ///
  /// In en, this message translates to:
  /// **'From the book'**
  String get coverFromBook;

  /// No description provided for @coverYourImage.
  ///
  /// In en, this message translates to:
  /// **'Your image'**
  String get coverYourImage;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
