import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> fakeEpub({
  bool includeContainer = true,
  String packagePath = 'OEBPS/book.opf',
  String? containerXml,
}) {
  final archive = Archive()
    ..addFile(
      ArchiveFile.noCompress(
        'mimetype',
        20,
        ascii.encode('application/epub+zip'),
      ),
    );
  if (includeContainer) {
    archive.addFile(
      ArchiveFile.string(
        'META-INF/container.xml',
        containerXml ??
            '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="$packagePath" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''',
      ),
    );
  }
  archive.addFile(ArchiveFile.string('OEBPS/book.opf', '<package/>'));
  return ZipEncoder().encode(archive);
}

class FakeHttpClient implements HttpClient {
  FakeHttpClient(this.responses);

  final List<FakeResponse> responses;
  final requested = <Uri>[];
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final response = responses[requested.length];
    requested.add(url);
    return _FakeRequest(response);
  }

  @override
  void close({bool force = false}) {
    expect(force, isTrue);
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.response);

  final FakeResponse response;

  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    expect(headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
    return response;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  FakeResponse({
    this.statusCode = 200,
    this.contentLength = -1,
    String? location,
    this.body = const [],
    this.stream,
  }) {
    if (location != null) {
      headers.set(HttpHeaders.locationHeader, location);
    }
  }

  final List<List<int>> body;
  final Stream<List<int>>? stream;

  @override
  final int statusCode;

  @override
  final int contentLength;

  @override
  final HttpHeaders headers = _FakeHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => (stream ?? Stream<List<int>>.fromIterable(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  final _values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name] = value as String;
  }

  @override
  String? value(String name) => _values[name];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
