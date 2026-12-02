/// Lower case without Latin diacritics, so "Íslenska" sorts with the I words.
String latinSortKey(String name, {bool spanish = false}) {
  const from = 'àáâãäåçèéêëìíîïñòóôõöøùúûüýÿāćčďēěłńňřśšťůźżž';
  const to = 'aaaaaaceeeeiiiinoooooouuuuyyaccdeelnnrsstuzzz';
  final buffer = StringBuffer();
  final lower = name.toLowerCase().replaceAll('n\u0303', 'ñ');
  for (final rune in lower.runes) {
    if (rune >= 0x0300 && rune <= 0x036f) continue;
    final character = String.fromCharCode(rune);
    if (spanish && character == 'ñ') {
      // Sort every n-word before ñ, with both before o.
      buffer.write('n\uffff');
      continue;
    }
    final index = from.indexOf(character);
    buffer.write(index < 0 ? character : to[index]);
  }
  return buffer.toString();
}
