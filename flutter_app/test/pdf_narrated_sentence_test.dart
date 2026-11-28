import 'package:flutter_app/services/reader/pdf_reading_audio_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the narrated sentence ends at the next sentence stop', () {
    const text = 'Primeira frase aqui. Segunda frase vem depois! Terceira?';
    expect(narratedSentenceEnd(text, 0), 'Primeira frase aqui.'.length);
    expect(
      narratedSentenceEnd(text, 21),
      'Primeira frase aqui. Segunda frase vem depois!'.length,
    );
  });

  test('without a stop the sentence runs to the end of the text', () {
    expect(narratedSentenceEnd('sem ponto final', 4), 'sem ponto final'.length);
  });

  test(
    'a decimal point or abbreviation-like dot inside a word is not a stop',
    () {
      const text = 'O valor era 3.5 mil reais. Fim.';
      expect(narratedSentenceEnd(text, 0), 'O valor era 3.5 mil reais.'.length);
    },
  );
}
