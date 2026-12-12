import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_app/features/library/incoming_document_service.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a document the Android host rejects is reported', () async {
    final events = StreamController<IncomingDocument>();
    final reported = <String>[];
    final service = IncomingDocumentService(
      importCallback: (_) async {},
      pendingLoader: () async => const [],
      eventStream: events.stream,
      acknowledgeCallback: (_) async {},
      onImportError: reported.add,
    );
    await service.start();
    events.addError(
      PlatformException(
        code: 'DOCUMENT_IMPORT_FAILED',
        message: 'Could not validate or copy the incoming document',
      ),
    );
    await service.idle;
    expect(reported, ['Could not validate or copy the incoming document']);
    await service.dispose();
    await events.close();
  });

  test('a document the library rejects is reported and not acknowledged', () async {
    final reported = <String>[];
    final acknowledged = <IncomingDocument>[];
    final service = IncomingDocumentService(
      importCallback: (_) async =>
          throw const LibraryStoreException(4, 'synthetic invalid document'),
      pendingLoader: () async => const [
        IncomingDocument(path: '/tmp/synthetic.epub', displayName: 's.epub'),
      ],
      eventStream: const Stream.empty(),
      acknowledgeCallback: (document) async => acknowledged.add(document),
      onImportError: reported.add,
    );
    await service.start();
    await service.idle;
    expect(reported, ['synthetic invalid document']);
    expect(acknowledged, isEmpty);
    await service.dispose();
  });
}
