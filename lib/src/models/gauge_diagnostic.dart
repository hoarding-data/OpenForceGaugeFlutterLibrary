/// Classification of a non-fatal communication diagnostic.
enum GaugeDiagnosticType {
  /// A notification failed strict protocol validation and was discarded.
  malformedFrame,

  /// A valid frame used a response code this SDK intentionally does not expose.
  unsupportedFrame,

  /// The peripheral emitted the official low-power warning.
  lowPowerWarning,

  /// A command response arrived when no matching request was pending.
  unsolicitedResponse,

  /// Samples were dropped locally because the sole consumer stayed paused.
  localOverflow,

  /// Best-effort cleanup encountered a transport error.
  cleanupFailure,
}

/// A bounded, non-fatal communication diagnostic.
final class GaugeDiagnostic {
  /// Creates a diagnostic.
  const GaugeDiagnostic({
    required this.type,
    required this.message,
    this.count = 1,
  });

  /// Diagnostic category.
  final GaugeDiagnosticType type;

  /// Human-readable detail. Implementations keep this text bounded.
  final String message;

  /// Number of events summarized by this diagnostic.
  final int count;

  @override
  String toString() =>
      'GaugeDiagnostic(type: $type, count: $count, message: $message)';
}
