import 'dart:async';

import 'package:flutter_app/screens/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

// The viewer loads pages progressively: loadText() is null until a page arrives.
void main() {
  test(
    'text of a page still loading arrives once the page is loaded',
    () async {
      final document = _Document();
      final unloaded = _Page(document, null);
      document.pages = [unloaded];

      final text = pdfPageRawText(unloaded);
      await Future<void>.delayed(Duration.zero);
      final loaded = _Page(document, PdfPageRawText('FAROL AZUL', const []));
      document.pages = [loaded];
      document.changed(loaded);

      expect((await text)?.fullText, 'FAROL AZUL');
    },
  );

  test('a document closed before the page loads yields no text', () async {
    final document = _Document();
    final unloaded = _Page(document, null);
    document.pages = [unloaded];

    final text = pdfPageRawText(unloaded);
    await Future<void>.delayed(Duration.zero);
    unawaited(document.close());

    expect(await text, isNull);
  });
}

class _Document implements PdfDocument {
  final _events = StreamController<PdfDocumentEvent>.broadcast();

  @override
  List<PdfPage> pages = const [];

  @override
  Stream<PdfDocumentEvent> get events => _events.stream;

  void changed(PdfPage page) => _events.add(
    PdfDocumentPageStatusChangedEvent(
      this,
      changes: {1: PdfPageStatusModified(page: page)},
    ),
  );

  Future<void> close() => _events.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Page implements PdfPage {
  _Page(this.document, this._text);

  @override
  final PdfDocument document;
  final PdfPageRawText? _text;

  @override
  int get pageNumber => 1;

  @override
  bool get isLoaded => _text != null;

  @override
  Future<PdfPageRawText?> loadText() async => _text;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
