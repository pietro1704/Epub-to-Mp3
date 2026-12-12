import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/book_entity.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// A8 proof: an EPUB whose declared cover is an SVG file left a blank white card,
// because Image.memory cannot decode SVG. A cover that cannot be drawn must fall
// back to the placeholder instead of an empty tile.
void main() {
  testWidgets('a cover that cannot be decoded shows the placeholder', (
    tester,
  ) async {
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="6" height="9">'
        '<rect width="6" height="9" fill="#c0392b"/></svg>';
    final book = BookEntity(
      id: 'svg',
      title: 'Capa SVG Prova',
      author: 'Teste',
      filePath: '/tmp/svgcover.epub',
      displayFilename: 'svgcover.epub',
      addedAt: DateTime(2026, 11, 28),
      coverBase64: base64Encode(utf8.encode(svg)),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 160,
            height: 240,
            child: LibraryBookTile(
              book: book,
              onTap: () {},
              onLongPress: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byIcon(Icons.book), findsOneWidget);
  });
}
