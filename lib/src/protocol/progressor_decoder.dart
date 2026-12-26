// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import '../models/force_sample.dart';

const _weightResponse = 0x01;
const _commandResponse = 0x00;
const _lowPowerResponse = 0x04;
const _samplePayloadSize = 8;
const _newtonsPerKilogramForce = 9.80665;

/// A decoded Progressor notification.
sealed class ProgressorFrame {
  const ProgressorFrame();
}

/// One or more force samples from a single notification.
final class ProgressorMeasurementFrame extends ProgressorFrame {
  const ProgressorMeasurementFrame(this.samples);

  /// Samples in their packet order.
  final List<ForceSample> samples;
}

/// A four-byte command response interpreted as battery millivolts.
final class ProgressorCommandResponseFrame extends ProgressorFrame {
  const ProgressorCommandResponseFrame(this.payload);

  /// Exact response payload. Its meaning depends on the outstanding request.
  final Uint8List payload;
}

/// Official low-power warning.
final class ProgressorLowPowerFrame extends ProgressorFrame {
  const ProgressorLowPowerFrame();
}

/// Syntactically valid but intentionally unsupported response.
final class ProgressorUnsupportedFrame extends ProgressorFrame {
  const ProgressorUnsupportedFrame(this.tag, this.payloadLength);

  /// Response code from the notification.
  final int tag;

  /// Declared payload length.
  final int payloadLength;
}

/// Strict frame-validation failure.
final class ProgressorProtocolException implements Exception {
  const ProgressorProtocolException(this.message);

  /// Bounded explanation suitable for diagnostics.
  final String message;

  @override
  String toString() => 'ProgressorProtocolException: $message';
}

/// Decodes exactly one notification frame.
///
/// Notifications are treated as complete frames, matching the official API
/// and platform BLE notification semantics. A malformed measurement frame is
/// rejected atomically: no samples from that frame are returned.
ProgressorFrame decodeProgressorFrame(Uint8List bytes) {
  if (bytes.lengthInBytes < 2) {
    throw const ProgressorProtocolException('frame is shorter than the header');
  }

  final data = ByteData.sublistView(bytes);
  final tag = data.getUint8(0);
  final declaredLength = data.getUint8(1);
  final actualLength = bytes.lengthInBytes - 2;
  if (declaredLength != actualLength) {
    throw ProgressorProtocolException(
      'declared payload $declaredLength does not match $actualLength bytes',
    );
  }

  switch (tag) {
    case _commandResponse:
      return ProgressorCommandResponseFrame(
        Uint8List.sublistView(bytes, 2, bytes.lengthInBytes),
      );
    case _weightResponse:
      if (declaredLength == 0 ||
          declaredLength.remainder(_samplePayloadSize) != 0) {
        throw ProgressorProtocolException(
          'measurement payload length $declaredLength is not a positive '
          'multiple of $_samplePayloadSize',
        );
      }
      final samples = <ForceSample>[];
      for (var offset = 2; offset < bytes.lengthInBytes; offset += 8) {
        final kilogramForce = data.getFloat32(offset, Endian.little);
        if (!kilogramForce.isFinite) {
          throw const ProgressorProtocolException(
            'measurement contains a non-finite force value',
          );
        }
        samples.add(
          ForceSample(
            newtons: kilogramForce * _newtonsPerKilogramForce,
            deviceTimestampUs: data.getUint32(offset + 4, Endian.little),
          ),
        );
      }
      return ProgressorMeasurementFrame(List.unmodifiable(samples));
    case _lowPowerResponse:
      if (declaredLength != 0) {
        throw ProgressorProtocolException(
          'low-power warning has unexpected payload length $declaredLength',
        );
      }
      return const ProgressorLowPowerFrame();
    default:
      return ProgressorUnsupportedFrame(tag, declaredLength);
  }
}

/// Decodes the official battery command response payload.
int decodeBatteryMillivolts(Uint8List payload) {
  if (payload.lengthInBytes != 4) {
    throw ProgressorProtocolException(
      'battery response requires 4 bytes, got ${payload.lengthInBytes}',
    );
  }
  return ByteData.sublistView(payload).getUint32(0, Endian.little);
}
