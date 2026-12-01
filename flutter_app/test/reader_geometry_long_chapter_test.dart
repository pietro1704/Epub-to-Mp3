// A8-FLUTTER-APP-FREEZES-HEAVY / TABLET-FLUTTER-NO-BOOK-NO-AUDIO-20261201:
// finding a range in a long chapter must not rescan the chapter per paragraph.
import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('finding a range in a long chapter stays fast', (tester) async {
    final lines = List.generate(
      3000,
      (i) => 'Paragraph $i ${'synthetic words here ' * 8}',
    );
    final source = lines.join('\n');
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: Column(key: key, children: [for (final l in lines) Text(l)]),
        ),
      ),
    );
    final geometry = ReaderDocumentGeometry.measure(
      key.currentContext!.findRenderObject()! as RenderBox,
      source,
    );
    final last = source.indexOf('Paragraph 2999 ');

    final watch = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      expect(
        geometry.boxesFor(TextRange(start: last, end: last + 9)),
        isNotEmpty,
      );
    }

    expect(watch.elapsedMilliseconds, lessThan(1000));
  });
}
