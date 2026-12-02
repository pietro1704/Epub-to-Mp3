import 'package:flutter_app/screens/models_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// iPhone ModelsRootRows.rows: system languages, then the library's, then choices and installed
// voices, in that order, not alphabetical.
void main() {
  test('the Models root keeps the iPhone order and lists each language once', () {
    final order = modelsRootLanguageOrder(
      system: ['pt', 'en'],
      books: ['de', 'pt'],
      choices: ['fr', 'es'],
      installed: ['it', 'de'],
      catalog: {'pt', 'en', 'de', 'fr', 'es', 'it'},
    );
    expect(order, ['pt', 'en', 'de', 'es', 'fr', 'it']);
  });

  test('a language outside the catalog is not a row', () {
    expect(
      modelsRootLanguageOrder(system: ['xx', 'pt'], books: [], choices: [], installed: [], catalog: {'pt'}),
      ['pt'],
    );
  });
}
