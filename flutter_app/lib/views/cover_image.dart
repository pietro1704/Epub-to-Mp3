import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// A stored cover decoded at the size it is drawn instead of at its full resolution.
///
/// The decode width is the larger side of the box (in physical pixels), so a portrait cover
/// filling the box with [BoxFit.cover] or [BoxFit.contain] keeps its sharpness.
class CoverImage extends StatelessWidget {
  const CoverImage(
    this.bytes, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  });

  final Uint8List bytes;
  final double? width;
  final double? height;
  final BoxFit fit;
  final ImageErrorWidgetBuilder? errorBuilder;

  /// Physical decode width for a box of [width] x [height] logical pixels, or null when the
  /// box has no finite size (the picture is then decoded at full size, as before).
  static int? decodeWidth(
    double width,
    double height,
    double devicePixelRatio,
  ) {
    final sides = [width, height].where((side) => side.isFinite && side > 0);
    if (sides.isEmpty) return null;
    return (sides.reduce(math.max) * devicePixelRatio).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    Widget image(int? cacheWidth) => Image.memory(
      bytes,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      errorBuilder: errorBuilder,
    );
    if (width != null && height != null) {
      return image(decodeWidth(width!, height!, ratio));
    }
    return LayoutBuilder(
      builder: (context, constraints) => image(
        decodeWidth(
          width ?? constraints.maxWidth,
          height ?? constraints.maxHeight,
          ratio,
        ),
      ),
    );
  }
}
