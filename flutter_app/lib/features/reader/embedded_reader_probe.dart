/// Lets the owner of an embedded [RichReaderSurface] translate between a height inside the
/// surface and a scalar offset into its chapter text (the unit reading positions are saved in).
class EmbeddedReaderProbe {
  int? Function(double y)? _scalarAt;
  double? Function(int scalar)? _yOf;

  /// The scalar text offset at [y] below the top of the surface; null before it is measured.
  int? scalarAt(double y) => _scalarAt?.call(y);

  /// The height of [scalar] below the top of the surface; null before it is measured.
  double? yOf(int scalar) => _yOf?.call(scalar);

  void attach({
    required int? Function(double y) scalarAt,
    required double? Function(int scalar) yOf,
  }) {
    _scalarAt = scalarAt;
    _yOf = yOf;
  }

  void detach() {
    _scalarAt = null;
    _yOf = null;
  }
}
