/// One calibrated force measurement received from a gauge.
///
/// [newtons] is decoded from the protocol's signed float32 kilogram-force
/// value using exactly 9.80665 N/kgf. [deviceTimestampUs] is the raw unsigned
/// 32-bit device timestamp. It counts microseconds since the device began its
/// current measurement and may wrap or reset; it is not wall-clock time.
final class ForceSample {
  /// Creates an immutable force sample.
  const ForceSample({
    required this.newtons,
    required this.deviceTimestampUs,
  });

  /// Signed force in newtons.
  final double newtons;

  /// Raw unsigned device timestamp in microseconds (0 through 2^32 - 1).
  final int deviceTimestampUs;

  /// Signed force in kilogram-force, provided only as a physical unit
  /// conversion.
  double get kilogramForce => newtons / 9.80665;

  @override
  bool operator ==(Object other) =>
      other is ForceSample &&
      other.newtons == newtons &&
      other.deviceTimestampUs == deviceTimestampUs;

  @override
  int get hashCode => Object.hash(newtons, deviceTimestampUs);

  @override
  String toString() =>
      'ForceSample(newtons: $newtons, deviceTimestampUs: $deviceTimestampUs)';
}
