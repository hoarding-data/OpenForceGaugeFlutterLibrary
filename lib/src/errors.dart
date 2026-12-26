/// Stable categories for failures exposed by the SDK.
enum ForceGaugeErrorCode {
  /// Bluetooth permission was denied or has not been granted.
  permissionDenied,

  /// Bluetooth is powered off or otherwise unavailable.
  bluetoothUnavailable,

  /// An operation is unsupported on the host or peripheral.
  unsupportedOperation,

  /// A bounded operation exceeded its timeout.
  timeout,

  /// The discovered GATT service or characteristics are incompatible.
  incompatibleDevice,

  /// The BLE link disconnected unexpectedly.
  disconnected,

  /// The requested operation is invalid in the current lifecycle state.
  invalidState,

  /// Another mutually exclusive SDK operation is already active.
  operationInProgress,

  /// A second measurement stream consumer was attempted.
  measurementConsumerInUse,

  /// A protocol frame or response was malformed.
  malformedFrame,

  /// A BLE transport operation failed for another reason.
  transport,

  /// One or more bounded cleanup operations failed.
  cleanup,
}

/// An actionable failure raised by the SDK.
final class ForceGaugeException implements Exception {
  /// Creates a typed SDK exception.
  const ForceGaugeException(
    this.code,
    this.message, {
    this.operation,
    this.cause,
  });

  /// Stable failure category.
  final ForceGaugeErrorCode code;

  /// Human-readable explanation.
  final String message;

  /// Operation that failed, when applicable.
  final String? operation;

  /// Original platform or transport error, retained for diagnostics.
  final Object? cause;

  @override
  String toString() {
    final operationText = operation == null ? '' : ' during $operation';
    return 'ForceGaugeException($code$operationText): $message';
  }
}
