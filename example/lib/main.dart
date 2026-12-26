import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_force_gauge_flutter/open_force_gauge_flutter.dart';

void main() => runApp(const DiagnosticApp());

class DiagnosticApp extends StatelessWidget {
  const DiagnosticApp({super.key, this.autoCheckAvailability = true});

  final bool autoCheckAvailability;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Open Force Gauge Diagnostic',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      useMaterial3: true,
    ),
    home: DiagnosticScreen(autoCheckAvailability: autoCheckAvailability),
  );
}

class DiagnosticScreen extends StatefulWidget {
  const DiagnosticScreen({super.key, required this.autoCheckAvailability});

  final bool autoCheckAvailability;

  @override
  State<DiagnosticScreen> createState() => _DiagnosticScreenState();
}

class _DiagnosticScreenState extends State<DiagnosticScreen> {
  final ForceGaugeClient _client = ForceGaugeClient();
  final List<GaugeDevice> _devices = [];
  final List<StreamSubscription<Object?>> _subscriptions = [];
  final TextEditingController _calibrationMassController =
      TextEditingController();

  static final RegExp _calibrationMassPattern = RegExp(r'^\d*(?:[.,]\d*)?$');

  GaugeAvailability _availability = GaugeAvailability.unknown;
  GaugeState _state = GaugeState.disconnected;
  GaugeDevice? _selected;
  ForceSample? _latest;
  String _status = 'Check Bluetooth, then discover or use the web picker.';
  int _sampleCount = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(
        _client.states.listen((state) {
          if (mounted) setState(() => _state = state);
        }),
      )
      ..add(
        _client.measurements.listen((sample) {
          if (!mounted) return;
          setState(() {
            _latest = sample;
            _sampleCount++;
          });
        }),
      )
      ..add(
        _client.errors.listen((error) {
          if (mounted) setState(() => _status = error.toString());
        }),
      )
      ..add(
        _client.diagnostics.listen((diagnostic) {
          if (mounted) setState(() => _status = diagnostic.message);
        }),
      );
    if (widget.autoCheckAvailability) unawaited(_checkAvailability());
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _calibrationMassController.dispose();
    unawaited(_client.dispose());
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '$label…';
    });
    try {
      await action();
      if (mounted) setState(() => _status = '$label completed.');
    } on Object catch (error) {
      if (mounted) setState(() => _status = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkAvailability() => _run('Check Bluetooth', () async {
    final availability = await _client.getAvailability();
    if (mounted) setState(() => _availability = availability);
  });

  Future<void> _requestPermissions() =>
      _run('Request Bluetooth permission', _client.requestPermissions);

  Future<void> _scan() => _run('Discover gauges', () async {
    final devices = await _client.scan();
    if (!mounted) return;
    setState(() {
      _devices
        ..clear()
        ..addAll(devices);
      if (_selected != null && !_devices.contains(_selected)) {
        _selected = null;
      }
    });
  });

  Future<void> _pick() => _run('Open platform picker', () async {
    final device = await _client.selectDevice();
    if (!mounted) return;
    setState(() {
      if (!_devices.contains(device)) _devices.add(device);
      _selected = device;
    });
  });

  Future<void> _connect() => _run('Connect', () async {
    final device = _selected;
    if (device == null) {
      throw StateError('Select a discovered device first.');
    }
    await _client.connect(device);
  });

  Future<void> _calibrate() async {
    final input = _calibrationMassController.text.trim().replaceAll(',', '.');
    final massKg = double.tryParse(input);
    if (massKg == null || !massKg.isFinite || massKg <= 0) {
      setState(() {
        _status = 'Enter a positive calibration mass in kilograms.';
      });
      return;
    }
    await _run('Calibrate and save', () => _client.calibrate(massKg));
  }

  @override
  Widget build(BuildContext context) {
    final connected =
        _state == GaugeState.ready ||
        _state == GaugeState.startRequested ||
        _state == GaugeState.streaming;
    final ready = _state == GaugeState.ready;
    final acquiring =
        _state == GaugeState.startRequested || _state == GaugeState.streaming;

    return Scaffold(
      appBar: AppBar(title: const Text('Force Gauge Diagnostic')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Bluetooth: ${_availability.name}'),
          Text('Client state: ${_state.name}'),
          Text('Status: $_status'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy ? null : _checkAvailability,
                child: const Text('Check Bluetooth'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _requestPermissions,
                child: const Text('Request permission'),
              ),
              FilledButton.tonal(
                onPressed: _busy || connected ? null : _scan,
                child: const Text('Discover'),
              ),
              FilledButton.tonal(
                onPressed: _busy || connected ? null : _pick,
                child: const Text('Web picker'),
              ),
            ],
          ),
          const Divider(height: 32),
          Text('Candidates', style: Theme.of(context).textTheme.titleMedium),
          if (_devices.isEmpty) const Text('No candidates yet.'),
          for (final device in _devices)
            ListTile(
              selected: device == _selected,
              onTap: connected
                  ? null
                  : () => setState(() => _selected = device),
              title: Text(device.name ?? 'Unnamed gauge'),
              subtitle: Text('${device.id}  RSSI ${device.rssi ?? 'unknown'}'),
              trailing: Icon(
                device == _selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _busy || connected || _selected == null
                    ? null
                    : _connect,
                child: const Text('Connect selected'),
              ),
              OutlinedButton(
                onPressed: _busy || !connected
                    ? null
                    : () => _run('Disconnect', _client.disconnect),
                child: const Text('Disconnect'),
              ),
            ],
          ),
          const Divider(height: 32),
          Text('Instrument', style: Theme.of(context).textTheme.titleMedium),
          const Text(
            'Tare completion means command sent, not tare settled. If the '
            'device stops streaming during tare, wait for its hardware and '
            'press Start again. To calibrate, tare with no load, apply a known '
            'mass, enter that mass below, then calibrate. Calibration sends '
            'save immediately and requires another Start.',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: TextField(
                  key: const ValueKey('calibrationMassKg'),
                  controller: _calibrationMassController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    TextInputFormatter.withFunction((oldValue, newValue) {
                      return _calibrationMassPattern.hasMatch(newValue.text)
                          ? newValue
                          : oldValue;
                    }),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Calibration mass',
                    suffixText: 'kg',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              FilledButton.tonal(
                onPressed: _busy || !connected ? null : _calibrate,
                child: const Text('Calibrate & save'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy || !connected
                    ? null
                    : () => _run('Send tare', _client.tare),
                child: const Text('Tare'),
              ),
              FilledButton(
                onPressed: _busy || !ready
                    ? null
                    : () => _run('Send start', _client.start),
                child: const Text('Start'),
              ),
              FilledButton.tonal(
                onPressed: _busy || !acquiring
                    ? null
                    : () => _run('Send stop', _client.stop),
                child: const Text('Stop'),
              ),
            ],
          ),
          const Divider(height: 32),
          Text(
            _latest == null
                ? 'No force sample received.'
                : '${_latest!.newtons.toStringAsFixed(3)} N '
                      '(${_latest!.kilogramForce.toStringAsFixed(3)} kgf)',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            _latest == null
                ? 'Raw device timestamp: —'
                : 'Raw device timestamp: ${_latest!.deviceTimestampUs} µs',
          ),
          Text('Samples received: $_sampleCount'),
        ],
      ),
    );
  }
}
