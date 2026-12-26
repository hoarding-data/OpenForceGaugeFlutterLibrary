// ignore_for_file: public_member_api_docs

import 'dart:async';
import 'dart:typed_data';

import 'package:open_force_gauge_flutter/src/models/gauge_state.dart';
import 'package:open_force_gauge_flutter/src/protocol/progressor_uuids.dart';
import 'package:open_force_gauge_flutter/src/transport/ble_transport.dart';

final class FakeBleTransport implements BleTransport {
  final scanController = StreamController<TransportScanResult>.broadcast();
  final valueController = StreamController<Uint8List>.broadcast();
  final connectionController =
      StreamController<TransportConnectionEvent>.broadcast();
  final calls = <String>[];
  final writes = <Uint8List>[];
  final writeResponseModes = <bool>[];

  GaugeAvailability availability = GaugeAvailability.available;
  TransportScanResult selectedDevice = const TransportScanResult(
    id: 'selected',
    name: 'Progressor_Selected',
    rssi: -42,
    advertisedServices: [progressorServiceUuid],
  );
  List<TransportService> services = compatibleServices();
  final failures = <String, Object>{};
  Completer<void>? connectBlocker;
  bool scanning = false;

  static List<TransportService> compatibleServices({
    bool writeWithResponse = true,
    bool writeWithoutResponse = true,
  }) =>
      [
        TransportService(
          uuid: progressorServiceUuid,
          characteristics: [
            const TransportCharacteristic(
              uuid: progressorDataPointUuid,
              canNotify: true,
              canWriteWithResponse: false,
              canWriteWithoutResponse: false,
            ),
            TransportCharacteristic(
              uuid: progressorControlPointUuid,
              canNotify: false,
              canWriteWithResponse: writeWithResponse,
              canWriteWithoutResponse: writeWithoutResponse,
            ),
          ],
        ),
      ];

  void fail(String operation, Object error) => failures[operation] = error;

  void emitScan(TransportScanResult result) => scanController.add(result);

  void emitValue(List<int> value) =>
      valueController.add(Uint8List.fromList(value));

  void emitDisconnect([Object? error]) => connectionController.add(
        TransportConnectionEvent(
          deviceId: 'device-1',
          connected: false,
          error: error,
        ),
      );

  void _record(String operation) {
    calls.add(operation);
    final error = failures[operation];
    if (error != null) throw error;
  }

  @override
  Stream<TransportScanResult> get scanResults => scanController.stream;

  @override
  Stream<TransportConnectionEvent> connectionEvents(String deviceId) =>
      connectionController.stream;

  @override
  Stream<Uint8List> characteristicValues({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
  }) =>
      valueController.stream;

  @override
  Future<GaugeAvailability> getAvailability() async {
    _record('availability');
    return availability;
  }

  @override
  Future<void> requestPermissions() async => _record('permissions');

  @override
  Future<void> startScan() async {
    _record('startScan');
    scanning = true;
  }

  @override
  Future<void> stopScan() async {
    _record('stopScan');
    scanning = false;
  }

  @override
  Future<TransportScanResult> selectDevice({
    required String serviceUuid,
    required String namePrefix,
  }) async {
    _record('selectDevice');
    return selectedDevice;
  }

  @override
  Future<void> connect(String deviceId, {required Duration timeout}) async {
    _record('connect');
    await connectBlocker?.future;
  }

  @override
  Future<List<TransportService>> discoverServices(
    String deviceId, {
    required Duration timeout,
  }) async {
    _record('discoverServices');
    return services;
  }

  @override
  Future<void> subscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  }) async =>
      _record('subscribe');

  @override
  Future<void> unsubscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  }) async =>
      _record('unsubscribe');

  @override
  Future<void> write({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Uint8List value,
    required bool withResponse,
    required Duration timeout,
  }) async {
    _record('write');
    writes.add(Uint8List.fromList(value));
    writeResponseModes.add(withResponse);
  }

  @override
  Future<void> disconnect(String deviceId, {required Duration timeout}) async =>
      _record('disconnect');

  @override
  Future<void> dispose() async => _record('dispose');

  Future<void> close() async {
    await scanController.close();
    await valueController.close();
    await connectionController.close();
  }
}
