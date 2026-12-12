import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart';

String readerFontName(AppLocalizations t, ReaderFontFamily font) =>
    switch (font) {
      ReaderFontFamily.original => t.readerUseBookFont,
      ReaderFontFamily.serif => t.readerFontSerif,
      ReaderFontFamily.sans => t.readerFontSans,
      ReaderFontFamily.mono => t.readerFontMono,
    };

class ReaderFontCatalogScreen extends StatelessWidget {
  const ReaderFontCatalogScreen({super.key, required this.selected});

  final ReaderFontFamily selected;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(t.fontLabel)),
      body: ListView(
        children: [
          for (final font in ReaderFontFamily.values)
            ListTile(
              title: Text(readerFontName(t, font)),
              subtitle: font == ReaderFontFamily.original
                  ? null
                  : Text(
                      'Aa Bb Cc — ação, coração, português',
                      style: TextStyle(
                        fontFamily: font.flutterFontFamily,
                        fontSize: 18,
                      ),
                    ),
              selected: selected == font,
              trailing: selected == font ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop(font),
            ),
        ],
      ),
    );
  }
}
