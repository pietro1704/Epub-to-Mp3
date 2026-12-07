import "package:flutter_app/features/reader/reader_document_geometry.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("normalizing a long chapter stays cheap on the UI thread", () {
    // The reader normalizes the whole chapter on its UI thread every time it
    // measures; a device busy with synthesis turned that into a multi-second ANR.
    final source = List.filled(40000, "Frase de teste   com espaços.\n").join();
    final watch = Stopwatch()..start();
    final normalized = NormalizedReaderText(source);
    watch.stop();
    expect(normalized.text.length, greaterThan(0));
    expect(watch.elapsedMilliseconds, lessThan(250));
  });

  test("whitespace classification matches the regular expression \\s", () {
    final expression = RegExp(r"\s");
    final all = String.fromCharCodes([for (var i = 0; i < 0x10000; i++) i]);
    final normalized = NormalizedReaderText("a${all}b");
    final expected = StringBuffer("a");
    var gap = false;
    for (var i = 0; i < all.length; i++) {
      if (expression.hasMatch(all[i])) {
        if (!gap) expected.write(" ");
        gap = true;
      } else {
        expected.write(all[i]);
        gap = false;
      }
    }
    expected.write("b");
    expect(normalized.text, expected.toString().trimRight());
  });
}
