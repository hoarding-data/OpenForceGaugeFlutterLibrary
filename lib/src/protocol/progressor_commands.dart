import 'dart:typed_data';

/// Progressor-compatible command encoders.
abstract final class ProgressorCommands {
  /// Tare the instrument. Completion only means the BLE write completed.
  static Uint8List tare() => Uint8List.fromList(const [0x64]);

  /// Request continuous weight measurement.
  static Uint8List startMeasurement() => Uint8List.fromList(const [0x65]);

  /// Request measurement stop.
  static Uint8List stopMeasurement() => Uint8List.fromList(const [0x66]);

  /// Collect a calibration point for a known positive mass in kilograms.
  static Uint8List calibrate(double massKg) {
    if (!massKg.isFinite || massKg <= 0) {
      throw ArgumentError.value(
        massKg,
        'massKg',
        'must be positive and finite',
      );
    }

    final command = Uint8List(5);
    final data = ByteData.sublistView(command);
    data.setUint8(0, 0x69);
    data.setFloat32(1, massKg, Endian.little);

    // A finite Dart double can overflow or underflow when encoded as float32.
    final encodedMassKg = data.getFloat32(1, Endian.little);
    if (!encodedMassKg.isFinite || encodedMassKg <= 0) {
      throw ArgumentError.value(
        massKg,
        'massKg',
        'must be representable as a positive finite float32',
      );
    }
    return command;
  }

  /// Persist the current calibration.
  static Uint8List saveCalibration() => Uint8List.fromList(const [0x6a]);

  /// Request the battery voltage in millivolts.
  static Uint8List requestBatteryVoltage() => Uint8List.fromList(const [0x6f]);
}
