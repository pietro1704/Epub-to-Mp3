import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/reader_document_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

// A8 2026-12-06: flutter_html rebuilt its paragraphs after a picture decoded, and the
// reader kept measuring the old ones: page turns saved no position. The measurement
// has to tell when its paragraphs left the tree so the reader measures again.
void main() {
  testWidgets('a measurement knows when its paragraphs left the tree', (
    tester,
  ) async {
    final content = GlobalKey();
    Widget page(Key paragraphKey) => MaterialApp(
      home: Column(
        key: content,
        children: [Text('Uma frase do capítulo.', key: paragraphKey)],
      ),
    );
    await tester.pumpWidget(page(const ValueKey('first')));
    final geometry = ReaderDocumentGeometry.measure(
      content.currentContext!.findRenderObject()! as RenderBox,
      'Uma frase do capítulo.',
    );
    expect(geometry.paragraphs, isNotEmpty);
    expect(geometry.detached, isFalse);
    expect(geometry.sourceOffsetAt(0), isNotNull);

    // Same text, new paragraph objects: the old measurement lost its boxes.
    await tester.pumpWidget(page(const ValueKey('rebuilt')));
    expect(geometry.detached, isTrue);
  });
}
