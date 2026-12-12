import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/library/library_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // LibraryScreenController.swift:251: the clear-tag filter is "library.allBooks" on the iPhone.
  for (final item in [('en', 'All books'), ('pt', 'Todos os livros'), ('es', 'Todos los libros')]) {
    testWidgets('the clear-tag chip reads like the iPhone in ${item.$1}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(item.$1),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LibraryFilterControls(
              searchQuery: '',
              selectedTag: null,
              allTags: const ['Latin 1'],
              onSearchChanged: (_) {},
              onTagChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.widgetWithText(FilterChip, item.$2), findsOneWidget);
    });
  }

  testWidgets(
    'filter controls preserve tag identity and clear only the selected tag',
    (tester) async {
      String? selectedTag = 'Latin 1';
      final selections = <String?>[];
      final searches = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => LibraryFilterControls(
                searchQuery: 'book',
                selectedTag: selectedTag,
                allTags: const ['Latin 1', 'Latin 2'],
                onSearchChanged: searches.add,
                onTagChanged: (value) {
                  selections.add(value);
                  update(() => selectedTag = value);
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Latin 2'));
      await tester.pump();
      expect(selections, ['Latin 2']);
      await tester.tap(find.text('Latin 2'));
      await tester.pump();
      expect(selections, ['Latin 2', null]);
      await tester.enterText(find.byType(EditableText), 'book');
      searches.clear();
      await tester.tap(find.byIcon(Icons.clear));
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      expect(searches, ['']);
      expect(selections, ['Latin 2', null]);
    },
  );
}
