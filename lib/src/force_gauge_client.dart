import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'errors.dart';
import 'models/force_sample.dart';
import 'models/gauge_device.dart';
import 'models/gauge_diagnostic.dart';
import 'models/gauge_state.dart';
import 'protocol/progressor_commands.dart';
import 'protocol/progressor_decoder.dart';
import 'protocol/progressor_uuids.dart';
import 'transport/ble_transport.dart';
import 'transport/universal_ble_transport.dart';

/// Client for one Progressor-compatible force-gauge session.
///
/// The production constructor uses `universal_ble` exclusively. No command
/// implies device-side completion: command methods complete after their BLE
/// writes succeed. Only receipt of a valid measurement changes [state] from
/// [GaugeState.startRequested] to [GaugeState.streaming].
final class ForceGaugeClient {
  /// Creates a client using the production `universal_ble` transport.
  factory ForceGaugeClient({
    Duration operationTimeout = const Duration(seconds: 10),
    int pausedSampleCapacity = 512,
  }) =>
      ForceGaugeClient._(
        UniversalBleTransport(),
        operationTimeout: operationTimeout,
        pausedSampleCapacity: pausedSampleCapacity,
      );

  ForceGaugeClient._(
    BleTransport transport, {
    this.operationTimeout = const Duration(seconds: 10),
    int pausedSampleCapacity = 512,
  })  : assert(pausedSampleCapacity > 0),
        _transport = transport,
        _measurements = _BoundedMeasurementChannel(pausedSampleCapacity) {
    _measurements.onOverflow = (count) {
      _emitDiagnostic(
        GaugeDiagnostic(
          type: GaugeDiagnosticType.localOverflow,
          message: 'Dropped $count oldest queued sample(s) while the sole '
              'measurement consumer was paused.',
          count: count,
        ),
      );
    };
  }

  final BleTransport _transport;

  /// Timeout applied to connection, discovery, GATT writes, and cleanup.
  final Duration operationTimeout;

  final StreamController<GaugeState> _stateController =
      StreamController<GaugeState>.broadcast(sync: true);
  final StreamController<ForceGaugeException> _errorController =
      StreamController<ForceGaugeException>.broadcast(sync: true);
  final StreamController<GaugeDiagnostic> _diagnosticController =
      StreamController<GaugeDiagnostic>.broadcast(sync: true);
  final _BoundedMeasurementChannel _measurements;

  GaugeState _state = GaugeState.disconnected;
  GaugeDevice? _device;
  StreamSubscription<TransportConnectionEvent>? _connectionSubscription;
  StreamSubscription<Uint8List>? _valueSubscription;
  Completer<Uint8List>? _pendingCommandResponse;
  Completer<void>? _scanCompletion;
  Completer<void>? _scanFinished;
  bool _operationActive = false;
  bool _writeWithResponse = true;
  bool _subscribed = false;
  bool _linkEstablished = false;
  bool _intentionalDisconnect = false;
  bool _acceptMeasurements = false;
  int _generation = 0;

  /// Current lifecycle state.
  GaugeState get state => _state;

  /// Connected device, or `null` when there is no active session.
  GaugeDevice? get device => _device;

  /// State changes. Read [state] for the current snapshot before listening.
  Stream<GaugeState> get states => _stateController.stream;

  /// Ordered force samples, with no replay, filtering, or aggregation.
  ///
  /// Exactly one consumer may listen at a time. Sequential consumers are
  /// allowed. When that consumer pauses, up to the configured capacity is
  /// retained; on overflow the oldest queued samples are dropped and a single
  /// [GaugeDiagnosticType.localOverflow] summary is emitted on resume.
  Stream<ForceSample> get measurements => _measurements.stream;

  /// Asynchronous typed failures such as unexpected disconnects and malformed
  /// notifications. Direct method failures are also thrown to their caller.
  Stream<ForceGaugeException> get errors => _errorController.stream;

  /// Bounded non-fatal protocol and cleanup diagnostics.
  Stream<GaugeDiagnostic> get diagnostics => _diagnosticController.stream;

  /// Returns current Bluetooth availability without prompting for permission.
  Future<GaugeAvailability> getAvailability() =>
      _mapFuture('check availability', _transport.getAvailability);

  /// Requests only the Bluetooth permissions required by `universal_ble`.
  ///
  /// The application decides when to call this method so OS prompts remain
  /// attached to user intent.
  Future<void> requestPermissions() =>
      _mapFuture('request permissions', _transport.requestPermissions);

  /// Scans for compatible candidates for [timeout].
  ///
  /// Results are deduplicated by opaque device ID. A device qualifies by an
  /// advertised Progressor service UUID or the documented `Progressor` name
  /// prefix; [connect] always performs authoritative GATT validation.
  Future<List<GaugeDevice>> scan({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _ensureNotDisposed('scan');
    if (_state != GaugeState.disconnected) {
      throw _invalidState('scan', 'Scanning requires a disconnected client.');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'must be positive');
    }
    if (_scanCompletion != null) {
      throw const ForceGaugeException(
        ForceGaugeErrorCode.operationInProgress,
        'A client-owned scan is already active.',
        operation: 'scan',
      );
    }

    final found = <String, GaugeDevice>{};
    final completion = Completer<void>();
    final finished = Completer<void>();
    _scanCompletion = completion;
    _scanFinished = finished;
    final subscription = _transport.scanResults.listen((result) {
      final advertisesService = result.advertisedServices.any(
        (uuid) => uuid.toLowerCase() == progressorServiceUuid,
      );
      final nameMatches = result.name?.startsWith('Progressor') ?? false;
      if (!advertisesService && !nameMatches) return;
      found[result.id] = GaugeDevice(
        id: result.id,
        name: result.name,
        rssi: result.rssi,
        advertisedProgressorService: advertisesService,
      );
    });
    Timer? timer;
    var started = false;
    try {
      await _mapFuture('start scan', _transport.startScan);
      started = true;
      timer = Timer(timeout, () {
        if (!completion.isCompleted) completion.complete();
      });
      await completion.future;
    } finally {
      timer?.cancel();
      await subscription.cancel();
      try {
        if (started) {
          await _mapFuture('stop scan', _transport.stopScan);
        }
      } finally {
        if (identical(_scanCompletion, completion)) _scanCompletion = null;
        if (identical(_scanFinished, finished)) _scanFinished = null;
        if (!finished.isCompleted) finished.complete();
      }
    }
    return List.unmodifiable(found.values);
  }

  /// Cancels this client's active scan. It never stops an unowned scan.
  Future<void> cancelScan() async {
    final completion = _scanCompletion;
    final finished = _scanFinished;
    if (completion != null && !completion.isCompleted) completion.complete();
    await finished?.future;
  }

  /// Opens the platform's user-gesture device picker when supported.
  ///
  /// This is intended for Web Bluetooth. With `universal_ble` 3.4.2, the iOS
  /// 18 AccessorySetupKit path needs host-app image/configuration objects and is
  /// therefore not exposed by this application-neutral API; use [scan] there.
  Future<GaugeDevice> selectDevice() async {
    _ensureNotDisposed('select device');
    if (_state != GaugeState.disconnected) {
      throw _invalidState(
        'select device',
        'Device selection requires a disconnected client.',
      );
    }
    final result = await _mapFuture(
      'select device',
      () => _transport.selectDevice(
        serviceUuid: progressorServiceUuid,
        namePrefix: 'Progressor',
      ),
    );
    return GaugeDevice(
      id: result.id,
      name: result.name,
      rssi: result.rssi,
      advertisedProgressorService: result.advertisedServices.any(
        (uuid) => uuid.toLowerCase() == progressorServiceUuid,
      ),
    );
  }

  /// Connects, validates GATT, installs the value listener, and subscribes.
  ///
  /// No tare or start command is sent automatically.
  Future<void> connect(GaugeDevice device) =>
      _runExclusive('connect', () async {
        if (_state != GaugeState.disconnected) {
          throw _invalidState('connect', 'Client is not disconnected.');
        }
        await cancelScan();
        final generation = ++_generation;
        _device = device;
        _intentionalDisconnect = false;
        _linkEstablished = false;
        _setState(GaugeState.connecting);
        _connectionSubscription = _transport
            .connectionEvents(device.id)
            .listen((event) => _onConnectionEvent(event, generation));
        try {
          await _mapFuture(
            'connect',
            () => _transport.connect(device.id, timeout: operationTimeout),
          );
          _ensureGeneration(generation);
          _linkEstablished = true;
          final services = await _mapFuture(
            'discover services',
            () => _transport.discoverServices(
              device.id,
              timeout: operationTimeout,
            ),
          );
          _ensureGeneration(generation);
          final profile = _validateProfile(services);
          _writeWithResponse = profile.writeWithResponse;
          _valueSubscription = _transport
              .characteristicValues(
            deviceId: device.id,
            serviceUuid: progressorServiceUuid,
            characteristicUuid: progressorDataPointUuid,
          )
              .listen(
            (bytes) => _onNotification(bytes, generation),
            onError: (Object error, StackTrace stackTrace) {
              _emitError(_mapError('receive notification', error));
            },
          );
          await _mapFuture(
            'subscribe',
            () => _transport.subscribe(
              deviceId: device.id,
              serviceUuid: progressorServiceUuid,
              characteristicUuid: progressorDataPointUuid,
              timeout: operationTimeout,
            ),
          );
          _ensureGeneration(generation);
          _subscribed = true;
          _setState(GaugeState.ready);
        } on Object {
          await _cleanupSession(disconnectTransport: true);
          _setState(GaugeState.disconnected);
          rethrow;
        }
      });

  /// Sends the official tare command.
  ///
  /// Completion means only that the BLE write completed. The SDK performs no
  /// host-side subtraction and assumes no device-side completion delay.
  Future<void> tare() => _runExclusive('tare', () async {
        _requireConnected('tare');
        final previousState = _state;
        await _write(ProgressorCommands.tare(), 'tare');
        _acceptMeasurements = false;
        if (previousState == GaugeState.startRequested ||
            previousState == GaugeState.streaming) {
          _setState(GaugeState.ready);
        }
      });

  /// Collects a calibration point for [massKg] and immediately requests save.
  ///
  /// [massKg] must be positive, finite, and representable as a float32. The
  /// command completes after the two ordered BLE writes; it does not wait for
  /// device-side calibration or persistence. Calibration ends acquisition, so
  /// a successful calibration write closes the local sample gate and returns
  /// an acquiring client to [GaugeState.ready], even if the save write fails.
  Future<void> calibrate(double massKg) async {
    final calibrationCommand = ProgressorCommands.calibrate(massKg);
    await _runExclusive('calibrate', () async {
      _requireConnected('calibrate');
      final wasAcquiring =
          _state == GaugeState.startRequested || _state == GaugeState.streaming;
      await _write(calibrationCommand, 'calibrate');
      _acceptMeasurements = false;
      if (wasAcquiring) _setState(GaugeState.ready);
      await _write(ProgressorCommands.saveCalibration(), 'save calibration');
    });
  }

  /// Sends the official start-measurement command.
  ///
  /// Valid notifications may be accepted immediately while the write is in
  /// flight. On success, state is `startRequested` unless a sample already
  /// changed it to `streaming`.
  Future<void> start() => _runExclusive('start', () async {
        if (_state != GaugeState.ready) {
          throw _invalidState('start', 'Start requires the ready state.');
        }
        _acceptMeasurements = true;
        try {
          await _write(ProgressorCommands.startMeasurement(), 'start');
          if (_state != GaugeState.streaming) {
            _setState(GaugeState.startRequested);
          }
        } on Object {
          _acceptMeasurements = false;
          rethrow;
        }
      });

  /// Sends the official stop command and immediately closes the local sample
  /// gate. Repeated stop in the ready state is a no-op.
  Future<void> stop() => _runExclusive('stop', () async {
        _requireConnected('stop');
        if (_state == GaugeState.ready) return;
        final previousState = _state;
        _acceptMeasurements = false;
        try {
          await _write(ProgressorCommands.stopMeasurement(), 'stop');
          _setState(GaugeState.ready);
        } on Object {
          _acceptMeasurements = true;
          _setState(previousState);
          rethrow;
        }
      });

  /// Requests the official battery voltage response in millivolts.
  ///
  /// The official protocol requires measurement to be stopped first, so this
  /// operation is available only in [GaugeState.ready]. Requests are serialized
  /// because command responses contain no request identifier.
  Future<int> readBatteryVoltage({
    Duration responseTimeout = const Duration(seconds: 3),
  }) =>
      _runExclusive('read battery voltage', () async {
        if (_state != GaugeState.ready) {
          throw _invalidState(
            'read battery voltage',
            'Battery voltage requires a connected, stopped gauge.',
          );
        }
        final response = Completer<Uint8List>();
        _pendingCommandResponse = response;
        try {
          await _write(
            ProgressorCommands.requestBatteryVoltage(),
            'request battery voltage',
          );
          final payload = await response.future.timeout(
            responseTimeout,
            onTimeout: () => throw const ForceGaugeException(
              ForceGaugeErrorCode.timeout,
              'No matching battery response was received.',
              operation: 'read battery voltage',
            ),
          );
          try {
            return decodeBatteryMillivolts(payload);
          } on ProgressorProtocolException catch (error) {
            throw ForceGaugeException(
              ForceGaugeErrorCode.malformedFrame,
              error.message,
              operation: 'read battery voltage',
              cause: error,
            );
          }
        } finally {
          if (identical(_pendingCommandResponse, response)) {
            _pendingCommandResponse = null;
          }
        }
      });

  /// Stops acquisition best-effort, unsubscribes, disconnects, and makes the
  /// client reusable. Cleanup is bounded by [operationTimeout].
  Future<void> disconnect() {
    _ensureNotDisposed('disconnect');
    if (_state == GaugeState.connecting) return _cancelConnection();
    return _runExclusive('disconnect', () async {
      if (_state == GaugeState.disconnected) return;
      if (_state == GaugeState.disposed) {
        throw _invalidState('disconnect', 'Client is disposed.');
      }
      _intentionalDisconnect = true;
      _acceptMeasurements = false;
      final wasAcquiring =
          _state == GaugeState.startRequested || _state == GaugeState.streaming;
      _setState(GaugeState.disconnecting);
      final failures = <Object>[];
      if (_device != null && wasAcquiring) {
        try {
          await _write(ProgressorCommands.stopMeasurement(), 'disconnect stop');
        } on Object catch (error) {
          failures.add(error);
        }
      }
      failures.addAll(await _cleanupSession(disconnectTransport: true));
      _setState(GaugeState.disconnected);
      if (failures.isNotEmpty) {
        throw ForceGaugeException(
          ForceGaugeErrorCode.cleanup,
          '${failures.length} cleanup operation(s) failed.',
          operation: 'disconnect',
          cause: failures.first,
        );
      }
    });
  }

  Future<void> _cancelConnection() async {
    _intentionalDisconnect = true;
    _acceptMeasurements = false;
    _generation++;
    _setState(GaugeState.disconnecting);
    final failures = await _cleanupSession(disconnectTransport: true);
    _setState(GaugeState.disconnected);
    if (failures.isNotEmpty) {
      throw ForceGaugeException(
        ForceGaugeErrorCode.cleanup,
        '${failures.length} cleanup operation(s) failed while cancelling '
        'the connection.',
        operation: 'disconnect',
        cause: failures.first,
      );
    }
  }

  /// Performs idempotent terminal cleanup and closes all owned streams.
  Future<void> dispose() async {
    if (_state == GaugeState.disposed) return;
    Object? failure;
    try {
      if (_state != GaugeState.disconnected) await disconnect();
    } on Object catch (error) {
      failure = error;
      _emitDiagnostic(
        GaugeDiagnostic(
          type: GaugeDiagnosticType.cleanupFailure,
          message: _bounded(error.toString()),
        ),
      );
    }
    await cancelScan();
    try {
      await _transport.dispose().timeout(operationTimeout);
    } on Object catch (error) {
      failure ??= error;
    }
    _setState(GaugeState.disposed);
    await _measurements.close();
    await _stateController.close();
    await _errorController.close();
    await _diagnosticController.close();
    if (failure != null) {
      throw ForceGaugeException(
        ForceGaugeErrorCode.cleanup,
        'Client reached disposed state, but cleanup reported a failure.',
        operation: 'dispose',
        cause: failure,
      );
    }
  }

  Future<T> _runExclusive<T>(
      String operation, Future<T> Function() action) async {
    _ensureNotDisposed(operation);
    if (_operationActive) {
      throw ForceGaugeException(
        ForceGaugeErrorCode.operationInProgress,
        'Another state-changing operation is active.',
        operation: operation,
      );
    }
    _operationActive = true;
    try {
      return await action();
    } finally {
      _operationActive = false;
    }
  }

  Future<T> _mapFuture<T>(String operation, Future<T> Function() action) async {
    try {
      return await action();
    } on ForceGaugeException {
      rethrow;
    } on Object catch (error) {
      throw _mapError(operation, error);
    }
  }

  ForceGaugeException _mapError(String operation, Object error) {
    if (error is ForceGaugeException) return error;
    if (error is BleTransportException) {
      final code = switch (error.kind) {
        TransportFailureKind.permission => ForceGaugeErrorCode.permissionDenied,
        TransportFailureKind.unavailable =>
          ForceGaugeErrorCode.bluetoothUnavailable,
        TransportFailureKind.timeout => ForceGaugeErrorCode.timeout,
        TransportFailureKind.unsupported =>
          ForceGaugeErrorCode.unsupportedOperation,
        TransportFailureKind.disconnected => ForceGaugeErrorCode.disconnected,
        TransportFailureKind.busy => ForceGaugeErrorCode.operationInProgress,
        TransportFailureKind.other => ForceGaugeErrorCode.transport,
      };
      return ForceGaugeException(
        code,
        error.message,
        operation: operation,
        cause: error.cause ?? error,
      );
    }
    return ForceGaugeException(
      ForceGaugeErrorCode.transport,
      _bounded(error.toString()),
      operation: operation,
      cause: error,
    );
  }

  _Profile _validateProfile(List<TransportService> services) {
    final service = services.where(
      (candidate) => candidate.uuid.toLowerCase() == progressorServiceUuid,
    );
    if (service.isEmpty) {
      throw const ForceGaugeException(
        ForceGaugeErrorCode.incompatibleDevice,
        'Progressor service is missing.',
        operation: 'connect',
      );
    }
    final characteristics = service.first.characteristics;
    final data = characteristics.where(
      (candidate) => candidate.uuid.toLowerCase() == progressorDataPointUuid,
    );
    final control = characteristics.where(
      (candidate) => candidate.uuid.toLowerCase() == progressorControlPointUuid,
    );
    if (data.isEmpty || !data.first.canNotify) {
      throw const ForceGaugeException(
        ForceGaugeErrorCode.incompatibleDevice,
        'Progressor data point is missing the Notify property.',
        operation: 'connect',
      );
    }
    if (control.isEmpty ||
        (!control.first.canWriteWithResponse &&
            !control.first.canWriteWithoutResponse)) {
      throw const ForceGaugeException(
        ForceGaugeErrorCode.incompatibleDevice,
        'Progressor control point has no supported write property.',
        operation: 'connect',
      );
    }
    return _Profile(writeWithResponse: control.first.canWriteWithResponse);
  }

  Future<void> _write(Uint8List value, String operation) {
    final currentDevice = _device;
    if (currentDevice == null) {
      throw _invalidState(operation, 'No gauge is connected.');
    }
    return _mapFuture(
      operation,
      () => _transport.write(
        deviceId: currentDevice.id,
        serviceUuid: progressorServiceUuid,
        characteristicUuid: progressorControlPointUuid,
        value: value,
        withResponse: _writeWithResponse,
        timeout: operationTimeout,
      ),
    );
  }

  void _onNotification(Uint8List bytes, int generation) {
    if (generation != _generation || _state == GaugeState.disposed) return;
    try {
      final frame = decodeProgressorFrame(bytes);
      switch (frame) {
        case ProgressorMeasurementFrame(:final samples):
          if (!_acceptMeasurements) return;
          if (_state != GaugeState.streaming) _setState(GaugeState.streaming);
          for (final sample in samples) {
            _measurements.add(sample);
          }
        case ProgressorCommandResponseFrame(:final payload):
          final pending = _pendingCommandResponse;
          if (pending == null || pending.isCompleted) {
            _emitDiagnostic(
              const GaugeDiagnostic(
                type: GaugeDiagnosticType.unsolicitedResponse,
                message: 'Ignored a command response with no pending request.',
              ),
            );
          } else {
            pending.complete(Uint8List.fromList(payload));
          }
        case ProgressorLowPowerFrame():
          _emitDiagnostic(
            const GaugeDiagnostic(
              type: GaugeDiagnosticType.lowPowerWarning,
              message: 'Gauge reported low power and may shut down.',
            ),
          );
        case ProgressorUnsupportedFrame(:final tag, :final payloadLength):
          _emitDiagnostic(
            GaugeDiagnostic(
              type: GaugeDiagnosticType.unsupportedFrame,
              message:
                  'Ignored response tag 0x${tag.toRadixString(16).padLeft(2, '0')} '
                  'with $payloadLength payload byte(s).',
            ),
          );
      }
    } on ProgressorProtocolException catch (error) {
      final exception = ForceGaugeException(
        ForceGaugeErrorCode.malformedFrame,
        error.message,
        operation: 'decode notification',
        cause: error,
      );
      _emitError(exception);
      _emitDiagnostic(
        GaugeDiagnostic(
          type: GaugeDiagnosticType.malformedFrame,
          message: _bounded(error.message),
        ),
      );
    }
  }

  void _onConnectionEvent(TransportConnectionEvent event, int generation) {
    if (generation != _generation ||
        event.connected ||
        !_linkEstablished ||
        _intentionalDisconnect ||
        _state == GaugeState.disposed ||
        _state == GaugeState.disconnected) {
      return;
    }
    unawaited(_handleUnexpectedDisconnect(event, generation));
  }

  Future<void> _handleUnexpectedDisconnect(
    TransportConnectionEvent event,
    int generation,
  ) async {
    if (generation != _generation) return;
    _acceptMeasurements = false;
    _linkEstablished = false;
    final pending = _pendingCommandResponse;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const ForceGaugeException(
          ForceGaugeErrorCode.disconnected,
          'Gauge disconnected before its response arrived.',
        ),
      );
    }
    _pendingCommandResponse = null;
    await _cleanupSession(disconnectTransport: false);
    _setState(GaugeState.disconnected);
    _emitError(
      ForceGaugeException(
        ForceGaugeErrorCode.disconnected,
        'Gauge disconnected unexpectedly.',
        operation: 'connection',
        cause: event.error,
      ),
    );
  }

  Future<List<Object>> _cleanupSession({
    required bool disconnectTransport,
  }) async {
    final failures = <Object>[];
    final currentDevice = _device;
    _acceptMeasurements = false;
    final pending = _pendingCommandResponse;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        const ForceGaugeException(
          ForceGaugeErrorCode.disconnected,
          'Session ended before the command response arrived.',
        ),
      );
    }
    _pendingCommandResponse = null;
    if (currentDevice != null && _subscribed) {
      try {
        await _transport
            .unsubscribe(
              deviceId: currentDevice.id,
              serviceUuid: progressorServiceUuid,
              characteristicUuid: progressorDataPointUuid,
              timeout: operationTimeout,
            )
            .timeout(operationTimeout);
      } on Object catch (error) {
        failures.add(error);
      }
    }
    _subscribed = false;
    await _valueSubscription?.cancel();
    _valueSubscription = null;
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    if (currentDevice != null && disconnectTransport) {
      try {
        await _transport
            .disconnect(currentDevice.id, timeout: operationTimeout)
            .timeout(operationTimeout);
      } on Object catch (error) {
        failures.add(error);
      }
    }
    _linkEstablished = false;
    _device = null;
    _intentionalDisconnect = false;
    _generation++;
    for (final failure in failures) {
      _emitDiagnostic(
        GaugeDiagnostic(
          type: GaugeDiagnosticType.cleanupFailure,
          message: _bounded(failure.toString()),
        ),
      );
    }
    return failures;
  }

  void _requireConnected(String operation) {
    if (_state != GaugeState.ready &&
        _state != GaugeState.startRequested &&
        _state != GaugeState.streaming) {
      throw _invalidState(operation, 'A ready connection is required.');
    }
  }

  void _ensureNotDisposed(String operation) {
    if (_state == GaugeState.disposed) {
      throw _invalidState(operation, 'Client is disposed.');
    }
  }

  void _ensureGeneration(int expected) {
    if (expected != _generation) {
      throw const ForceGaugeException(
        ForceGaugeErrorCode.disconnected,
        'Connection attempt was cancelled.',
        operation: 'connect',
      );
    }
  }

  ForceGaugeException _invalidState(String operation, String message) =>
      ForceGaugeException(
        ForceGaugeErrorCode.invalidState,
        message,
        operation: operation,
      );

  void _setState(GaugeState next) {
    if (_state == next) return;
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  void _emitError(ForceGaugeException error) {
    if (!_errorController.isClosed) _errorController.add(error);
  }

  void _emitDiagnostic(GaugeDiagnostic diagnostic) {
    if (!_diagnosticController.isClosed) {
      _diagnosticController.add(diagnostic);
    }
  }
}

/// Creates a client with an injected transport for package tests.
///
/// This function is deliberately hidden by the package's public export.
ForceGaugeClient createForceGaugeClientForTesting(
  BleTransport transport, {
  Duration operationTimeout = const Duration(seconds: 10),
  int pausedSampleCapacity = 512,
}) =>
    ForceGaugeClient._(
      transport,
      operationTimeout: operationTimeout,
      pausedSampleCapacity: pausedSampleCapacity,
    );

final class _Profile {
  const _Profile({required this.writeWithResponse});

  final bool writeWithResponse;
}

String _bounded(String value) =>
    value.length <= 240 ? value : '${value.substring(0, 237)}...';

final class _BoundedMeasurementChannel {
  _BoundedMeasurementChannel(this.capacity) : stream = _MeasurementStream._() {
    (stream as _MeasurementStream)._channel = this;
  }

  final int capacity;
  final Stream<ForceSample> stream;
  void Function(int count)? onOverflow;
  final ListQueue<ForceSample> _pausedSamples = ListQueue<ForceSample>();
  StreamController<ForceSample>? _active;
  bool _paused = false;
  bool _closed = false;
  int _dropped = 0;

  StreamSubscription<ForceSample> listen(
    void Function(ForceSample)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_closed) {
      return const Stream<ForceSample>.empty().listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
    }
    if (_active != null) {
      return Stream<ForceSample>.error(
        const ForceGaugeException(
          ForceGaugeErrorCode.measurementConsumerInUse,
          'Only one measurement consumer may listen at a time.',
          operation: 'listen to measurements',
        ),
      ).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
    }
    final controller = StreamController<ForceSample>(sync: true);
    _active = controller;
    controller.onPause = () => _paused = true;
    controller.onResume = _resume;
    controller.onCancel = () {
      if (identical(_active, controller)) {
        _active = null;
        _paused = false;
        _pausedSamples.clear();
        _dropped = 0;
      }
    };
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void add(ForceSample sample) {
    final controller = _active;
    if (_closed || controller == null) return;
    if (!_paused) {
      controller.add(sample);
      return;
    }
    if (_pausedSamples.length == capacity) {
      _pausedSamples.removeFirst();
      _dropped++;
    }
    _pausedSamples.addLast(sample);
  }

  void _resume() {
    _paused = false;
    if (_dropped > 0) {
      onOverflow?.call(_dropped);
      _dropped = 0;
    }
    final controller = _active;
    if (controller == null) {
      _pausedSamples.clear();
      return;
    }
    while (_pausedSamples.isNotEmpty && !_paused) {
      controller.add(_pausedSamples.removeFirst());
    }
  }

  Future<void> close() async {
    _closed = true;
    _pausedSamples.clear();
    await _active?.close();
    _active = null;
  }
}

final class _MeasurementStream extends Stream<ForceSample> {
  _MeasurementStream._();

  late _BoundedMeasurementChannel _channel;

  @override
  StreamSubscription<ForceSample> listen(
    void Function(ForceSample)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _channel.listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
}
