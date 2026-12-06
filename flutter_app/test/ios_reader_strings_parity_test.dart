// A8 parity run (dd9aab403): the reader, library and convert labels differed from the 16e
// (ios/EpubToMp3/EpubToMp3/Resources/*.lproj/Localizable.strings): "Índice" for "Sumário",
// "Buscar no livro" for "Pesquisar", "Aparência do texto" for "Ajustes de leitura", the
// overflow tooltip "Mostrar menu" for "Mais opções do leitor", and so on.
import 'package:flutter/widgets.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // key → (iOS key, en, pt-BR, es)
  final expected = <String, (String, String, String, String)>{
    'tableOfContents': ('reader.contents', 'Contents', 'Sumário', 'Contenido'),
    'searchInBook': ('reader.search', 'Search', 'Pesquisar', 'Buscar'),
    'readerAppearance': ('reader.settings', 'Reader settings', 'Ajustes de leitura', 'Ajustes de lectura'),
    'readerMoreOptions': ('reader.more', 'More reader options', 'Mais opções do leitor', 'Más opciones del lector'),
    'readerSettingsTitle': ('readerSettings.title', 'Reader', 'Leitor', 'Lector'),
    'readerThemeAuto': ('theme.default', 'Default', 'Padrão', 'Predeterminado'),
    'lineSpacingLabel': ('readerSettings.lineSpacing', 'Line spacing', 'Espaçamento entre linhas', 'Interlineado'),
    'removeFromLibrary': ('library.removeBook', 'Remove book', 'Remover livro', 'Eliminar libro'),
    'libraryDownloadWholeBook': ('library.downloadWholeBook', 'Download entire book', 'Baixar livro inteiro', 'Descargar libro entero'),
    'ttsUsePreferences': ('convert.usePreferences', 'Use preferences', 'Usar preferências', 'Usar preferencias'),
  };

  String read(AppLocalizations t, String key) => switch (key) {
    'tableOfContents' => t.tableOfContents,
    'searchInBook' => t.searchInBook,
    'readerAppearance' => t.readerAppearance,
    'readerMoreOptions' => t.readerMoreOptions,
    'readerSettingsTitle' => t.readerSettingsTitle,
    'readerThemeAuto' => t.readerThemeAuto,
    'lineSpacingLabel' => t.lineSpacingLabel,
    'removeFromLibrary' => t.removeFromLibrary,
    'libraryDownloadWholeBook' => t.libraryDownloadWholeBook,
    'ttsUsePreferences' => t.ttsUsePreferences,
    _ => throw ArgumentError(key),
  };

  for (final (index, locale) in const [Locale('en'), Locale('pt'), Locale('es')].indexed) {
    test('the ${locale.languageCode} labels match the iPhone Localizable.strings', () {
      final t = lookupAppLocalizations(locale);
      for (final MapEntry(:key, :value) in expected.entries) {
        final want = [value.$2, value.$3, value.$4][index];
        expect(read(t, key), want, reason: '$key mirrors ${value.$1}');
      }
    });
  }
}
