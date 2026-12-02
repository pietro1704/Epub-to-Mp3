import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

final nowPlayingArtworkProvider = FutureProvider.autoDispose
    .family<Uri?, Uint8List>((ref, cover) async {
      try {
        return await cacheNowPlayingArtwork(
          await getTemporaryDirectory(),
          cover,
        );
      } on Exception {
        // The media session can still publish the book and chapter without artwork.
        return null;
      }
    });

/// Android's media service decodes a local file. Publish it only after all
/// bytes are written so a reader never observes a partial image.
Future<Uri> cacheNowPlayingArtwork(Directory cache, Uint8List cover) async {
  final destination = File(
    '${cache.path}/now-playing-${sha256.convert(cover)}',
  );
  if (await destination.exists()) return destination.uri;

  final staging = await cache.createTemp('now-playing-');
  try {
    final temporary = File('${staging.path}/cover');
    await temporary.writeAsBytes(cover);
    await temporary.rename(destination.path);
    return destination.uri;
  } finally {
    await staging.delete(recursive: true);
  }
}
