/// Bluetooth adapter availability as seen by the production transport.
enum GaugeAvailability {
  /// Availability has not yet been determined or the adapter is resetting.
  unknown,

  /// Bluetooth LE is available and powered on.
  available,

  /// Bluetooth is available but powered off.
  poweredOff,

  /// The application is not authorized to use Bluetooth.
  unauthorized,

  /// Bluetooth LE or the requested operation is unsupported.
  unsupported,
}

/// Current lifecycle state of a force-gauge client.
enum GaugeState {
  /// No gauge is connected.
  disconnected,

  /// A connection and GATT validation are in progress.
  connecting,

  /// Connected, validated, subscribed, and ready for commands.
  ready,

  /// The start write completed, but no valid measurement has been observed.
  startRequested,

  /// At least one valid sample has been observed after the latest start.
  streaming,

  /// Session teardown is in progress.
  disconnecting,

  /// Terminal state after client disposal.
  disposed,
}
