// ignore_for_file: public_member_api_docs

import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import '../models/gauge_state.dart';
import 'ble_transport.dart';

/// The only production BLE transport used by this package.
final class UniversalBleTransport implements BleTransport {
  bool _ownsScan = false;

  @override
  Stream<TransportScanResult> get scanResults => UniversalBle.scanStream.map(
        (device) => TransportScanResult(
          id: device.deviceId,
          name: device.name,
          rssi: device.rssi,
          advertisedServices: List.unmodifiable(device.services),
        ),
      );

  @override
  Stream<TransportConnectionEvent> connectionEvents(String deviceId) =>
      UniversalBle.connectionChangeStream(deviceId).map(
        (event) => TransportConnectionEvent(
          deviceId: event.deviceId,
          connected: event.isConnected,
          error: event.errorCode ?? event.error,
        ),
      );

  @override
  Stream<Uint8List> characteristicValues({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
  }) =>
      UniversalBle.characteristicValueStream(
        deviceId,
        characteristicUuid,
        serviceId: serviceUuid,
      );

  @override
  Future<GaugeAvailability> getAvailability() async {
    final state = await _guard(
      'check availability',
      UniversalBle.getBluetoothAvailabilityState,
    );
    return switch (state) {
      AvailabilityState.poweredOn => GaugeAvailability.available,
      AvailabilityState.poweredOff => GaugeAvailability.poweredOff,
      AvailabilityState.unauthorized => GaugeAvailability.unauthorized,
      AvailabilityState.unsupported => GaugeAvailability.unsupported,
      AvailabilityState.unknown ||
      AvailabilityState.resetting =>
        GaugeAvailability.unknown,
    };
  }

  @override
  Future<void> requestPermissions() => _guard(
        'request permissions',
        () => UniversalBle.requestPermissions(),
      );

  @override
  Future<void> startScan() async {
    if (_ownsScan || await UniversalBle.isScanning()) {
      throw const BleTransportException(
        TransportFailureKind.busy,
        'A BLE scan is already active; this SDK will not stop an unowned scan.',
      );
    }
    await _guard(
      'start scan',
      () => UniversalBle.startScan(
        scanFilter: ScanFilter(connectableOnly: true),
        platformConfig: PlatformConfig(
          android: AndroidOptions(legacy: true),
        ),
        skipDuplicates: false,
      ),
    );
    _ownsScan = true;
  }

  @override
  Future<void> stopScan() async {
    if (!_ownsScan) return;
    try {
      await _guard('stop scan', UniversalBle.stopScan);
    } finally {
      _ownsScan = false;
    }
  }

  @override
  Future<TransportScanResult> selectDevice({
    required String serviceUuid,
    required String namePrefix,
  }) async {
    final device = await _guard(
      'select device',
      () => UniversalBle.requestDevice(
        scanFilter: ScanFilter(
          withServices: [serviceUuid],
          withNamePrefix: [namePrefix],
          connectableOnly: true,
        ),
        platformConfig: PickerPlatformConfig(
          web: WebOptions(optionalServices: [serviceUuid]),
        ),
      ),
    );
    return TransportScanResult(
      id: device.deviceId,
      name: device.name,
      rssi: device.rssi,
      advertisedServices: List.unmodifiable(device.services),
    );
  }

  @override
  Future<void> connect(String deviceId, {required Duration timeout}) => _guard(
        'connect',
        () => UniversalBle.connect(deviceId, timeout: timeout),
      );

  @override
  Future<List<TransportService>> discoverServices(
    String deviceId, {
    required Duration timeout,
  }) async {
    final services = await _guard(
      'discover services',
      () => UniversalBle.discoverServices(deviceId, timeout: timeout),
    );
    return List.unmodifiable(
      services.map(
        (service) => TransportService(
          uuid: service.uuid,
          characteristics: List.unmodifiable(
            service.characteristics.map(
              (characteristic) => TransportCharacteristic(
                uuid: characteristic.uuid,
                canNotify: characteristic.properties.contains(
                  CharacteristicProperty.notify,
                ),
                canWriteWithResponse: characteristic.properties.contains(
                  CharacteristicProperty.write,
                ),
                canWriteWithoutResponse: characteristic.properties.contains(
                  CharacteristicProperty.writeWithoutResponse,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Future<void> subscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  }) =>
      _guard(
        'subscribe',
        () => UniversalBle.subscribeNotifications(
          deviceId,
          serviceUuid,
          characteristicUuid,
          timeout: timeout,
        ),
      );

  @override
  Future<void> unsubscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  }) =>
      _guard(
        'unsubscribe',
        () => UniversalBle.unsubscribe(
          deviceId,
          serviceUuid,
          characteristicUuid,
          timeout: timeout,
        ),
      );

  @override
  Future<void> write({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Uint8List value,
    required bool withResponse,
    required Duration timeout,
  }) =>
      _guard(
        'write',
        () => UniversalBle.write(
          deviceId,
          serviceUuid,
          characteristicUuid,
          value,
          withoutResponse: !withResponse,
          timeout: timeout,
        ),
      );

  @override
  Future<void> disconnect(String deviceId, {required Duration timeout}) =>
      _guard(
        'disconnect',
        () => UniversalBle.disconnect(deviceId, timeout: timeout),
      );

  @override
  Future<void> dispose() => stopScan();
}

Future<T> _guard<T>(String operation, Future<T> Function() action) async {
  try {
    return await action();
  } on BleTransportException {
    rethrow;
  } on Object catch (error) {
    final bleError = error is UniversalBleException
        ? error
        : UniversalBleException.fromError(error);
    throw BleTransportException(
      _failureKind(bleError.code),
      '$operation failed: ${bleError.message}',
      cause: error,
    );
  }
}

TransportFailureKind _failureKind(UniversalBleErrorCode code) => switch (code) {
      UniversalBleErrorCode.bluetoothNotAllowed ||
      UniversalBleErrorCode.bluetoothUnauthorized ||
      UniversalBleErrorCode.accessDenied ||
      UniversalBleErrorCode.insufficientAuthorization =>
        TransportFailureKind.permission,
      UniversalBleErrorCode.bluetoothNotAvailable ||
      UniversalBleErrorCode.bluetoothNotEnabled ||
      UniversalBleErrorCode.webBluetoothGloballyDisabled =>
        TransportFailureKind.unavailable,
      UniversalBleErrorCode.connectionTimeout ||
      UniversalBleErrorCode.operationTimeout =>
        TransportFailureKind.timeout,
      UniversalBleErrorCode.notSupported ||
      UniversalBleErrorCode.notImplemented ||
      UniversalBleErrorCode.operationNotSupported =>
        TransportFailureKind.unsupported,
      UniversalBleErrorCode.deviceDisconnected ||
      UniversalBleErrorCode.connectionTerminated =>
        TransportFailureKind.disconnected,
      UniversalBleErrorCode.writeRequestBusy ||
      UniversalBleErrorCode.operationInProgress ||
      UniversalBleErrorCode.connectionInProgress ||
      UniversalBleErrorCode.stoppingScanInProgress =>
        TransportFailureKind.busy,
      _ => TransportFailureKind.other,
    };
