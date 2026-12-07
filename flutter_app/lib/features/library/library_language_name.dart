import 'package:common_locale_data/en.dart' show CommonLocaleDataEn, LocaleId;
import 'package:common_locale_data/es.dart' show CommonLocaleDataEs;
import 'package:common_locale_data/pt.dart' show CommonLocaleDataPt;

/// The localized name of a book's language, including any region or script.
String libraryLanguageName(String tag, String appLanguageCode) {
  final language = LocaleId.parse(tag);
  if (!language.isWellFormed || language.lang == null) return tag;

  final localeData = switch (appLanguageCode) {
    'es' => CommonLocaleDataEs(),
    'pt' => CommonLocaleDataPt(),
    _ => CommonLocaleDataEn(),
  };
  final canonical = language.canonicalize();
  if (!localeData.languages.languages.containsKey(canonical.langOrUnd)) {
    return tag;
  }
  return localeData.localeDisplayName.format(
    canonical,
    preferComposition: true,
  );
}
