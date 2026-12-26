import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_force_gauge_flutter/src/protocol/progressor_commands.dart';
import 'package:open_force_gauge_flutter/src/protocol/progressor_decoder.dart';
import 'package:open_force_gauge_flutter/src/protocol/progressor_uuids.dart';

void main() {
  group('verified constants and commands', () {
    test('UUIDs match the official service diagram', () {
      expect(
        progressorServiceUuid,
        '7e4e1701-1ea6-40c9-9dcc-13d34ffead57',
      );
      expect(
        progressorDataPointUuid,
        '7e4e1702-1ea6-40c9-9dcc-13d34ffead57',
      );
      expect(
        progressorControlPointUuid,
        '7e4e1703-1ea6-40c9-9dcc-13d34ffead57',
      );
    });

    test('no-argument commands are exactly one byte', () {
      expect(ProgressorCommands.tare(), [0x64]);
      expect(ProgressorCommands.startMeasurement(), [0x65]);
      expect(ProgressorCommands.stopMeasurement(), [0x66]);
      expect(ProgressorCommands.saveCalibration(), [0x6a]);
      expect(ProgressorCommands.requestBatteryVoltage(), [0x6f]);
    });

    test('calibration command is a positive finite float32 in kilograms', () {
      expect(
        ProgressorCommands.calibrate(10),
        [0x69, 0x00, 0x00, 0x20, 0x41],
      );
      for (final massKg in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        double.maxFinite,
        double.minPositive,
      ]) {
        expect(
          () => ProgressorCommands.calibrate(massKg),
          throwsArgumentError,
          reason: '$massKg',
        );
      }
    });
  });

  group('measurement decoder', () {
    test('decodes the official-style single-sample golden vector', () {
      final frame = decodeProgressorFrame(
        Uint8List.fromList([
          0x01,
          0x08,
          0x00,
          0x00,
          0x20,
          0x41,
          0xd4,
          0x30,
          0x00,
          0x00,
        ]),
      ) as ProgressorMeasurementFrame;

      expect(frame.samples, hasLength(1));
      expect(frame.samples.single.kilogramForce, closeTo(10, 1e-6));
      expect(frame.samples.single.newtons, closeTo(98.0665, 1e-6));
      expect(frame.samples.single.deviceTimestampUs, 12500);
    });

    test('decodes signed, zero, fractional, and batched values in order', () {
      final bytes = _measurementFrame([
        (-2.0, 0),
        (0.0, 0xffffffff),
        (1.25, 42),
      ]);
      final frame = decodeProgressorFrame(bytes) as ProgressorMeasurementFrame;

      expect(frame.samples.map((sample) => sample.kilogramForce), [
        closeTo(-2, 1e-6),
        closeTo(0, 1e-6),
        closeTo(1.25, 1e-6),
      ]);
      expect(
        frame.samples.map((sample) => sample.deviceTimestampUs),
        [0, 0xffffffff, 42],
      );
    });

    test('respects a Uint8List view offset and length', () {
      final frameBytes = _measurementFrame([(3.5, 123)]);
      final backing = Uint8List(frameBytes.length + 2)
        ..[0] = 0xaa
        ..setRange(1, 1 + frameBytes.length, frameBytes)
        ..[backingLength(frameBytes)] = 0xbb;
      final view = Uint8List.sublistView(backing, 1, 1 + frameBytes.length);

      final frame = decodeProgressorFrame(view) as ProgressorMeasurementFrame;
      expect(frame.samples.single.kilogramForce, closeTo(3.5, 1e-6));
      expect(frame.samples.single.deviceTimestampUs, 123);
    });

    test('preserves timestamps around their raw uint32 wrap boundary', () {
      final frame = decodeProgressorFrame(
        _measurementFrame([(1, 0xfffffffe), (1, 0xffffffff), (1, 0)]),
      ) as ProgressorMeasurementFrame;
      expect(
        frame.samples.map((sample) => sample.deviceTimestampUs),
        [0xfffffffe, 0xffffffff, 0],
      );
    });

    test('rejects a non-finite batch atomically', () {
      final frame = _measurementFrame([(1, 1), (double.nan, 2), (3, 3)]);
      expect(
        () => decodeProgressorFrame(frame),
        throwsA(isA<ProgressorProtocolException>()),
      );
      expect(
        () => decodeProgressorFrame(
          _measurementFrame([(double.infinity, 1)]),
        ),
        throwsA(isA<ProgressorProtocolException>()),
      );
    });
  });

  group('frame validation', () {
    test('rejects empty, truncated, inconsistent, and trailing input', () {
      for (final bytes in <List<int>>[
        [],
        [1],
        [1, 8],
        [1, 7, 0, 0, 0, 0, 0, 0, 0],
        [1, 8, 0, 0, 0, 0, 0, 0, 0, 0, 99],
        [1, 0],
      ]) {
        expect(
          () => decodeProgressorFrame(Uint8List.fromList(bytes)),
          throwsA(isA<ProgressorProtocolException>()),
          reason: '$bytes',
        );
      }
    });

    test('valid unsupported tags remain distinguishable from force', () {
      final frame = decodeProgressorFrame(
        Uint8List.fromList([0x02, 0x02, 0xaa, 0xbb]),
      );
      expect(frame, isA<ProgressorUnsupportedFrame>());
    });

    test('low-power warning has no payload', () {
      expect(
        decodeProgressorFrame(Uint8List.fromList([0x04, 0x00])),
        isA<ProgressorLowPowerFrame>(),
      );
      expect(
        () => decodeProgressorFrame(Uint8List.fromList([0x04, 0x01, 0])),
        throwsA(isA<ProgressorProtocolException>()),
      );
    });

    test('bounded randomized malformed inputs never leak RangeError', () {
      final random = Random(7301);
      for (var index = 0; index < 500; index++) {
        final bytes = Uint8List.fromList(
          List.generate(random.nextInt(24), (_) => random.nextInt(256)),
        );
        try {
          decodeProgressorFrame(bytes);
        } on ProgressorProtocolException {
          // Expected strict rejection.
        }
      }
    });
  });

  group('command response', () {
    test('decodes exact little-endian battery millivolts', () {
      final frame = decodeProgressorFrame(
        Uint8List.fromList([0x00, 0x04, 0x74, 0x0e, 0x00, 0x00]),
      ) as ProgressorCommandResponseFrame;
      expect(decodeBatteryMillivolts(frame.payload), 3700);
    });

    test('does not invent a value for a wrong response width', () {
      expect(
        () => decodeBatteryMillivolts(Uint8List(0)),
        throwsA(isA<ProgressorProtocolException>()),
      );
    });
  });
}

int backingLength(Uint8List frame) => frame.length + 1;

Uint8List _measurementFrame(List<(double, int)> samples) {
  final bytes = Uint8List(2 + samples.length * 8);
  final data = ByteData.sublistView(bytes);
  data.setUint8(0, 1);
  data.setUint8(1, samples.length * 8);
  for (var index = 0; index < samples.length; index++) {
    final (kilogramForce, timestamp) = samples[index];
    final offset = 2 + index * 8;
    data.setFloat32(offset, kilogramForce, Endian.little);
    data.setUint32(offset + 4, timestamp, Endian.little);
  }
  return bytes;
}
