import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_force_gauge_flutter/open_force_gauge_flutter.dart';
import 'package:open_force_gauge_flutter/src/force_gauge_client.dart'
    show createForceGaugeClientForTesting;
import 'package:open_force_gauge_flutter/src/protocol/progressor_uuids.dart';
import 'package:open_force_gauge_flutter/src/transport/ble_transport.dart';

import 'support/fake_ble_transport.dart';

const _device = GaugeDevice(id: 'device-1', name: 'Progressor_Test');

void main() {
  late FakeBleTransport transport;
  late ForceGaugeClient client;

  setUp(() {
    transport = FakeBleTransport();
    client = createForceGaugeClientForTesting(
      transport,
      operationTimeout: const Duration(milliseconds: 100),
      pausedSampleCapacity: 2,
    );
  });

  tearDown(() async {
    try {
      await client.dispose();
    } on ForceGaugeException {
      // Tests that inject cleanup failures assert them directly.
    }
    await transport.close();
  });

  test('availability and permissions delegate without hidden prompts',
      () async {
    expect(await client.getAvailability(), GaugeAvailability.available);
    await client.requestPermissions();
    expect(transport.calls, ['availability', 'permissions']);
  });

  test('scan filters, deduplicates, updates, and releases ownership', () async {
    final scan = client.scan(timeout: const Duration(milliseconds: 30));
    await Future<void>.delayed(Duration.zero);
    transport.emitScan(
      const TransportScanResult(
        id: 'ignored',
        name: 'Other',
        rssi: -10,
        advertisedServices: [],
      ),
    );
    transport.emitScan(
      const TransportScanResult(
        id: 'one',
        name: 'Progressor_NameFallback',
        rssi: -80,
        advertisedServices: [],
      ),
    );
    transport.emitScan(
      const TransportScanResult(
        id: 'one',
        name: 'Progressor_NameFallback',
        rssi: -40,
        advertisedServices: [progressorServiceUuid],
      ),
    );
    final devices = await scan;

    expect(devices, hasLength(1));
    expect(devices.single.rssi, -40);
    expect(devices.single.advertisedProgressorService, isTrue);
    expect(transport.calls, ['startScan', 'stopScan']);
    expect(transport.scanning, isFalse);
  });

  test('scan cancellation returns collected candidates promptly', () async {
    final scan = client.scan(timeout: const Duration(seconds: 1));
    await Future<void>.delayed(Duration.zero);
    transport.emitScan(
      const TransportScanResult(
        id: 'one',
        name: 'Progressor_One',
        advertisedServices: [],
      ),
    );
    await client.cancelScan();
    expect(await scan, hasLength(1));
    expect(transport.scanning, isFalse);
  });

  test('successful connect discovers then subscribes without commands',
      () async {
    final states = <GaugeState>[];
    final stateSubscription = client.states.listen(states.add);
    await client.connect(_device);

    expect(client.state, GaugeState.ready);
    expect(client.device, _device);
    expect(transport.calls, ['connect', 'discoverServices', 'subscribe']);
    expect(transport.writes, isEmpty);
    expect(states, [GaugeState.connecting, GaugeState.ready]);
    await stateSubscription.cancel();
  });

  test('missing service is explicit and connection is cleaned up', () async {
    transport.services = const [];

    await expectLater(
      client.connect(_device),
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.incompatibleDevice,
        ),
      ),
    );
    expect(client.state, GaugeState.disconnected);
    expect(client.device, isNull);
    expect(transport.calls, ['connect', 'discoverServices', 'disconnect']);
  });

  test('connect validates Notify and a control write property', () async {
    transport.services = [
      const TransportService(
        uuid: progressorServiceUuid,
        characteristics: [
          TransportCharacteristic(
            uuid: progressorDataPointUuid,
            canNotify: false,
            canWriteWithResponse: false,
            canWriteWithoutResponse: false,
          ),
        ],
      ),
    ];
    await expectLater(
      client.connect(_device),
      throwsA(isA<ForceGaugeException>()),
    );
    expect(client.state, GaugeState.disconnected);
  });

  test('start uses verified command and transitions on first valid sample',
      () async {
    await client.connect(_device);
    final samples = <ForceSample>[];
    final subscription = client.measurements.listen(samples.add);

    await client.start();
    expect(client.state, GaugeState.startRequested);
    expect(transport.writes.single, [0x65]);
    transport.emitValue(_measurementFrame([(10, 12500), (-2, 25000)]));
    await _pump();

    expect(client.state, GaugeState.streaming);
    expect(samples, hasLength(2));
    expect(samples.first.newtons, closeTo(98.0665, 1e-6));
    expect(samples.last.newtons, closeTo(-19.6133, 1e-6));
    await subscription.cancel();
  });

  test('write without response is selected only when required by GATT',
      () async {
    transport.services = FakeBleTransport.compatibleServices(
      writeWithResponse: false,
    );
    await client.connect(_device);
    await client.tare();
    expect(transport.writeResponseModes.single, isFalse);
  });

  test('start write failure is typed and reports no false success', () async {
    await client.connect(_device);
    transport.fail(
      'write',
      const BleTransportException(
        TransportFailureKind.other,
        'injected write failure',
      ),
    );

    await expectLater(
      client.start(),
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.transport,
        ),
      ),
    );
    expect(client.state, GaugeState.ready);
  });

  test('stop closes local gate and repeated stop is a no-op', () async {
    await client.connect(_device);
    final samples = <ForceSample>[];
    final subscription = client.measurements.listen(samples.add);
    await client.start();
    transport.emitValue(_measurementFrame([(1, 1)]));
    await _pump();
    await client.stop();
    transport.emitValue(_measurementFrame([(2, 2)]));
    await _pump();
    await client.stop();

    expect(samples, hasLength(1));
    expect(transport.writes.map((value) => value.single), [0x65, 0x66]);
    expect(client.state, GaugeState.ready);
    await subscription.cancel();
  });

  test('tare after streaming closes acceptance and returns to ready', () async {
    await client.connect(_device);
    await client.start();
    transport.emitValue(_measurementFrame([(1, 1)]));
    await _pump();
    await client.tare();
    expect(client.state, GaugeState.ready);
    expect(transport.writes.map((value) => value.single), [0x65, 0x64]);
  });

  test('calibrate validates mass then writes calibration and save in order',
      () async {
    await client.connect(_device);

    await expectLater(client.calibrate(0), throwsArgumentError);
    expect(transport.writes, isEmpty);

    await client.calibrate(10);
    expect(transport.writes, [
      [0x69, 0x00, 0x00, 0x20, 0x41],
      [0x6a],
    ]);
    expect(client.state, GaugeState.ready);
  });

  test('calibrate after streaming closes acceptance and returns to ready',
      () async {
    await client.connect(_device);
    final samples = <ForceSample>[];
    final subscription = client.measurements.listen(samples.add);
    await client.start();
    transport.emitValue(_measurementFrame([(1, 1)]));
    await _pump();

    await client.calibrate(4.53592);
    transport.emitValue(_measurementFrame([(2, 2)]));
    await _pump();

    expect(client.state, GaugeState.ready);
    expect(samples, hasLength(1));
    expect(transport.writes.map((value) => value.first), [0x65, 0x69, 0x6a]);
    await subscription.cancel();
  });

  test('battery query correlates one exact response', () async {
    await client.connect(_device);
    final result = client.readBatteryVoltage();
    await _pump();
    transport.emitValue([0x00, 0x04, 0x74, 0x0e, 0x00, 0x00]);
    expect(await result, 3700);
    expect(transport.writes.single, [0x6f]);
  });

  test('battery timeout and late response remain explicit', () async {
    await client.connect(_device);
    final diagnostics = <GaugeDiagnostic>[];
    final subscription = client.diagnostics.listen(diagnostics.add);
    await expectLater(
      client.readBatteryVoltage(
        responseTimeout: const Duration(milliseconds: 5),
      ),
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.timeout,
        ),
      ),
    );
    transport.emitValue([0x00, 0x04, 0x74, 0x0e, 0x00, 0x00]);
    await _pump();
    expect(
      diagnostics.map((event) => event.type),
      contains(GaugeDiagnosticType.unsolicitedResponse),
    );
    await subscription.cancel();
  });

  test('unsupported and malformed notifications never become force', () async {
    await client.connect(_device);
    await client.start();
    final samples = <ForceSample>[];
    final diagnostics = <GaugeDiagnostic>[];
    final errors = <ForceGaugeException>[];
    final sampleSubscription = client.measurements.listen(samples.add);
    final diagnosticSubscription = client.diagnostics.listen(diagnostics.add);
    final errorSubscription = client.errors.listen(errors.add);
    transport.emitValue([0x02, 0x00]);
    transport.emitValue([0x01, 0x08, 0x00]);
    await _pump();

    expect(samples, isEmpty);
    expect(diagnostics, hasLength(2));
    expect(errors.single.code, ForceGaugeErrorCode.malformedFrame);
    await sampleSubscription.cancel();
    await diagnosticSubscription.cancel();
    await errorSubscription.cancel();
  });

  test('paused consumer has bounded drop-oldest behavior', () async {
    await client.connect(_device);
    await client.start();
    final samples = <ForceSample>[];
    final diagnostics = <GaugeDiagnostic>[];
    final sampleSubscription = client.measurements.listen(samples.add);
    final diagnosticSubscription = client.diagnostics.listen(diagnostics.add);
    sampleSubscription.pause();
    for (var index = 1; index <= 3; index++) {
      transport.emitValue(_measurementFrame([(index.toDouble(), index)]));
    }
    await _pump();
    sampleSubscription.resume();
    await _pump();

    expect(samples.map((sample) => sample.deviceTimestampUs), [2, 3]);
    expect(
      diagnostics.single.type,
      GaugeDiagnosticType.localOverflow,
    );
    expect(diagnostics.single.count, 1);
    await sampleSubscription.cancel();
    await diagnosticSubscription.cancel();
  });

  test('second concurrent measurement consumer gets a typed stream error',
      () async {
    final first = client.measurements.listen((_) {});
    final error = await client.measurements.first.then<Object?>(
      (_) => null,
      onError: (Object value) => value,
    );
    expect(
      error,
      isA<ForceGaugeException>().having(
        (exception) => exception.code,
        'code',
        ForceGaugeErrorCode.measurementConsumerInUse,
      ),
    );
    await first.cancel();
  });

  test('unexpected disconnect resets session and emits typed error', () async {
    await client.connect(_device);
    await client.start();
    final errors = <ForceGaugeException>[];
    final subscription = client.errors.listen(errors.add);
    transport.emitDisconnect('radio lost');
    await _pump();
    await _pump();

    expect(client.state, GaugeState.disconnected);
    expect(client.device, isNull);
    expect(errors.single.code, ForceGaugeErrorCode.disconnected);
    await subscription.cancel();
  });

  test('conflicting state-changing operations fail deterministically',
      () async {
    transport.connectBlocker = Completer<void>();
    final connecting = client.connect(_device);
    await _pump();
    await expectLater(
      client.connect(_device),
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.operationInProgress,
        ),
      ),
    );
    transport.connectBlocker!.complete();
    await connecting;
  });

  test('disconnect cancels an in-flight connection and cleans up', () async {
    transport.connectBlocker = Completer<void>();
    final connecting = client.connect(_device);
    await _pump();

    await client.disconnect();
    expect(client.state, GaugeState.disconnected);
    expect(transport.calls, ['connect', 'disconnect']);

    transport.connectBlocker!.complete();
    await expectLater(
      connecting,
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.disconnected,
        ),
      ),
    );
    expect(client.state, GaugeState.disconnected);
  });

  test('disconnect sends stop while acquiring and cleans up in order',
      () async {
    await client.connect(_device);
    await client.start();
    transport.calls.clear();
    transport.writes.clear();
    await client.disconnect();

    expect(transport.writes.single, [0x66]);
    expect(transport.calls, ['write', 'unsubscribe', 'disconnect']);
    expect(client.state, GaugeState.disconnected);
  });

  test('cleanup failure is bounded and state remains truthful', () async {
    await client.connect(_device);
    transport.fail(
      'unsubscribe',
      const BleTransportException(
        TransportFailureKind.other,
        'injected cleanup failure',
      ),
    );
    await expectLater(
      client.disconnect(),
      throwsA(
        isA<ForceGaugeException>().having(
          (error) => error.code,
          'code',
          ForceGaugeErrorCode.cleanup,
        ),
      ),
    );
    expect(client.state, GaugeState.disconnected);
  });
}

Future<void> _pump() => Future<void>.delayed(Duration.zero);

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
