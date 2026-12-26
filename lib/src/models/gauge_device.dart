/// A discovered force-gauge candidate.
///
/// [id] is an opaque platform identifier. It may not be a MAC address and is
/// not guaranteed to remain stable across platforms, browsers, or sessions.
final class GaugeDevice {
  /// Creates a device description.
  const GaugeDevice({
    required this.id,
    this.name,
    this.rssi,
    this.advertisedProgressorService = false,
  });

  /// Opaque identifier used to connect during this platform session.
  final String id;

  /// Advertised name, if supplied by the peripheral.
  final String? name;

  /// Most recently observed signal strength in dBm, when available.
  final int? rssi;

  /// Whether discovery observed the Progressor service UUID.
  ///
  /// `false` may mean the candidate matched the documented `Progressor` name
  /// fallback. Compatibility is always verified after connection.
  final bool advertisedProgressorService;

  @override
  bool operator ==(Object other) => other is GaugeDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'GaugeDevice(id: $id, name: $name, rssi: $rssi, '
      'advertisedProgressorService: $advertisedProgressorService)';
}
