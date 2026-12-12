import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';

// #1891 parity: PDF search ignores case and accents, keeping match offsets.
void main() {
  test('accents and case are ignored', () {
    expect(pdfSearchOffsets('Ação e AÇÃO', 'acao'), [0, 7]);
    expect(pdfSearchOffsets('cafe café', 'CAFÉ'), [0, 5]);
  });

  test('folding keeps string length so offsets stay valid', () {
    const s = 'Árvore ÇÃO ñandú';
    expect(foldForSearch(s).length, s.length);
  });
}
