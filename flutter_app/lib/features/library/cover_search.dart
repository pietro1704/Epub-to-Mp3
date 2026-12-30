import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' show Platform;
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../models/book_entity.dart';
import '../conversion/converter_core_json.dart';
import '../conversion/desktop_ffi_bindings.dart';

/// Sends one JSON request of the Rust cover search contract; null when it cannot be answered.
typedef CoverSearchCall = Future<String?> Function(String request);

typedef _CoverSearchNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

CoverSearchCall platformCoverSearch() => Platform.isAndroid
    ? _androidSearch
    : Platform.isIOS
    ? (String _) async => null
    : _desktopSearch;

Future<String?> _androidSearch(String request) =>
    const MethodChannel('epub_to_mp3/embedded_converter')
        .invokeMethod<String>('coverSearch', {'request': request});

Future<String?> _desktopSearch(String request) {
  final library = converterLibraryPath();
  return Isolate.run(() => _search(library, request));
}

String? _search(String libraryPath, String request) {
  final library = ffi.DynamicLibrary.open(libraryPath);
  final search = library
      .lookupFunction<_CoverSearchNative, _CoverSearchNative>(
        'converter_cover_search_json_v1',
      );
  final free = library.lookupFunction<FfiStringNative, FfiStringDart>(
    'converter_string_free',
  );
  final input = request.toNativeUtf8();
  try {
    final result = search(input);
    if (result == ffi.nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      free(result);
    }
  } finally {
    malloc.free(input);
  }
}

/// One cover offered by the chooser.
class CoverCandidate {
  const CoverCandidate(this.json);
  final Map<String, dynamic> json;

  /// The picture the user chose from their files.
  static const fileId = 'file';
  static const file = CoverCandidate({
    'id': fileId,
    'source': fileId,
    'title': '',
    'author': '',
    'thumbnail': '',
    'image': '',
  });

  String get id => json['id'] as String;
  String get source => json['source'] as String;
  String get title => json['title'] as String? ?? '';
  String get author => json['author'] as String? ?? '';
  String get thumbnail => json['thumbnail'] as String? ?? '';
  String get image => json['image'] as String? ?? '';
}

enum CoverMessage { failed, searching, offline, unavailable, empty }

/// The "Change cover" chooser. Rust plans, searches, ranks and validates; nothing changes
/// until the caller stores what [apply] returns.
class CoverChooserModel extends ChangeNotifier {
  CoverChooserModel({required this.book, CoverSearchCall? call})
    : _call = call ?? platformCoverSearch();

  static const _thumbnailWorkers = 4;

  final BookEntity book;
  final CoverSearchCall _call;

  String query = '';
  List<CoverCandidate> candidates = const [];
  String? recommendedId;
  String? selectedId;
  final thumbnails = <String, Uint8List>{};
  bool isSearching = false;
  bool isApplying = false;

  /// Rust's list from `plan`; empty until it answers.
  List<String> _sources = const [];
  List<CoverCandidate> _found = [];
  Uint8List? _fileImage;
  String? _picked;
  bool _isOffline = false;
  bool _sourceFailed = false;
  bool _hasImageError = false;
  bool _disposed = false;

  /// Answers for an earlier search or a closed dialog are dropped.
  int _generation = 0;

  /// Rankings answer in any order; only the latest one is shown.
  int _rankings = 0;

  bool get canApply => selectedId != null && !isApplying;

  CoverMessage? get message {
    if (_hasImageError) return CoverMessage.failed;
    if (isSearching) return CoverMessage.searching;
    if (_isOffline) return CoverMessage.offline;
    if (candidates.isNotEmpty) return null;
    return _sourceFailed ? CoverMessage.unavailable : CoverMessage.empty;
  }

  Future<void> start() => _planAndSearch(null);

  /// Searches [text], or the planned query, in the sources Rust lists.
  Future<void> _planAndSearch(String? text) async {
    final generation = _generation;
    isSearching = true;
    final plan = await _send({
      'action': 'plan',
      'title': book.title,
      'author': book.author ?? '',
      'fileName': book.displayFilename,
    });
    if (_disposed || generation != _generation) return;
    final sources = (plan?['sources'] as List?)?.cast<String>() ?? const [];
    if (sources.isEmpty) {
      query = text ?? book.resolvedTitle;
      isSearching = false;
      _sourceFailed = true;
      notifyListeners();
      return;
    }
    _sources = sources;
    await search(text ?? plan?['query'] as String? ?? book.resolvedTitle);
  }

  Future<void> search(String text) async {
    final generation = ++_generation;
    if (_sources.isEmpty) return _planAndSearch(text);
    query = text;
    _found = [];
    _isOffline = false;
    _sourceFailed = false;
    _hasImageError = false;
    isApplying = false;
    if (_picked != CoverCandidate.fileId) _picked = null;
    isSearching = true;
    var pending = _sources.length;
    await Future.wait([
      _rank(),
      for (final source in _sources)
        () async {
          final answer = await _send({
            'action': 'search',
            'source': source,
            'query': text,
            'bookPath': book.filePath,
          });
          if (_disposed || generation != _generation) return;
          pending--;
          isSearching = pending > 0;
          _isOffline = _isOffline || answer?['error'] == 'offline';
          _sourceFailed =
              _sourceFailed || const ['limited', 'failed'].contains(answer?['error']);
          final found = [
            for (final item in answer?['candidates'] as List? ?? const [])
              CoverCandidate((item as Map).cast<String, dynamic>()),
          ];
          _found = [..._found, ...found];
          await Future.wait([_rank(), _loadThumbnails(found, generation)]);
        }(),
    ]);
  }

  void select(String id) {
    if (!candidates.any((c) => c.id == id)) return;
    _picked = id;
    selectedId = id;
    _hasImageError = false;
    notifyListeners();
  }

  /// Offers a picture from the user's files as the selected cover.
  Future<void> chooseImage(String path) async {
    final generation = _generation;
    final image = await _image({'path': path, 'maxEdge': 600});
    if (_disposed || generation != _generation) return;
    _hasImageError = image == null;
    if (image != null) {
      _fileImage = image;
      thumbnails[CoverCandidate.fileId] = image;
      _picked = CoverCandidate.fileId;
    }
    await _rank();
  }

  /// The selected cover as JPEG bytes; null when it cannot be fetched.
  Future<Uint8List?> apply() async {
    final candidate = candidates.where((c) => c.id == selectedId).firstOrNull;
    if (candidate == null || isApplying) return null;
    if (candidate.id == CoverCandidate.fileId) return _fileImage;
    final generation = _generation;
    isApplying = true;
    _hasImageError = false;
    notifyListeners();
    final image = await _image({
      'url': candidate.image,
      'bookPath': book.filePath,
      'maxEdge': 600,
    });
    if (_disposed || generation != _generation) return null;
    isApplying = false;
    _hasImageError = image == null;
    notifyListeners();
    return image;
  }

  Future<void> _rank() async {
    final ranked = ++_rankings;
    final answer = await _send({
      'action': 'rank',
      'query': query,
      'candidates': [for (final c in _found) c.json],
      'picked': ?_picked,
    });
    if (_disposed || ranked != _rankings || answer == null) return;
    candidates = [
      if (_fileImage != null) CoverCandidate.file,
      for (final item in answer['candidates'] as List)
        CoverCandidate((item as Map).cast<String, dynamic>()),
    ];
    recommendedId = answer['recommended'] as String?;
    selectedId = candidates.any((c) => c.id == _picked)
        ? _picked
        : answer['selected'] as String?;
    notifyListeners();
  }

  Future<void> _loadThumbnails(
    List<CoverCandidate> found,
    int generation,
  ) async {
    final queue = found.where((c) => !thumbnails.containsKey(c.id)).toList();
    Future<void> worker() async {
      while (queue.isNotEmpty && !_disposed && generation == _generation) {
        final candidate = queue.removeAt(0);
        final image = await _image({
          'url': candidate.thumbnail,
          'bookPath': book.filePath,
          'maxEdge': 300,
        });
        if (image == null || _disposed) continue;
        thumbnails[candidate.id] = image;
        notifyListeners();
      }
    }

    await Future.wait([for (var i = 0; i < _thumbnailWorkers; i++) worker()]);
  }

  Future<Uint8List?> _image(Map<String, dynamic> request) async {
    final answer = await _send({'action': 'image', ...request});
    final encoded = answer?['imageBase64'] as String?;
    return encoded == null ? null : base64Decode(encoded);
  }

  Future<Map<String, dynamic>?> _send(Map<String, dynamic> request) async {
    try {
      final answer = await _call(jsonEncode(request));
      return answer == null
          ? null
          : jsonDecode(answer) as Map<String, dynamic>;
    } catch (error) {
      debugPrint('Cover search unavailable: ${error.runtimeType}');
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
