// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import '../models/gauge_state.dart';

enum TransportFailureKind {
  permission,
  unavailable,
  timeout,
  unsupported,
  disconnected,
  busy,
  other,
}

final class BleTransportException implements Exception {
  const BleTransportException(this.kind, this.message, {this.cause});

  final TransportFailureKind kind;
  final String message;
  final Object? cause;

  @override
  String toString() => 'BleTransportException($kind): $message';
}

final class TransportScanResult {
  const TransportScanResult({
    required this.id,
    required this.advertisedServices,
    this.name,
    this.rssi,
  });

  final String id;
  final String? name;
  final int? rssi;
  final List<String> advertisedServices;
}

final class TransportCharacteristic {
  const TransportCharacteristic({
    required this.uuid,
    required this.canNotify,
    required this.canWriteWithResponse,
    required this.canWriteWithoutResponse,
  });

  final String uuid;
  final bool canNotify;
  final bool canWriteWithResponse;
  final bool canWriteWithoutResponse;
}

final class TransportService {
  const TransportService({required this.uuid, required this.characteristics});

  final String uuid;
  final List<TransportCharacteristic> characteristics;
}

final class TransportConnectionEvent {
  const TransportConnectionEvent({
    required this.deviceId,
    required this.connected,
    this.error,
  });

  final String deviceId;
  final bool connected;
  final Object? error;
}

abstract interface class BleTransport {
  Stream<TransportScanResult> get scanResults;

  Stream<TransportConnectionEvent> connectionEvents(String deviceId);

  Stream<Uint8List> characteristicValues({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
  });

  Future<GaugeAvailability> getAvailability();

  Future<void> requestPermissions();

  Future<void> startScan();

  Future<void> stopScan();

  Future<TransportScanResult> selectDevice({
    required String serviceUuid,
    required String namePrefix,
  });

  Future<void> connect(String deviceId, {required Duration timeout});

  Future<List<TransportService>> discoverServices(
    String deviceId, {
    required Duration timeout,
  });

  Future<void> subscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  });

  Future<void> unsubscribe({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Duration timeout,
  });

  Future<void> write({
    required String deviceId,
    required String serviceUuid,
    required String characteristicUuid,
    required Uint8List value,
    required bool withResponse,
    required Duration timeout,
  });

  Future<void> disconnect(String deviceId, {required Duration timeout});

  Future<void> dispose();
}
