# open_force_gauge_flutter

An application-neutral Flutter client for discovering, connecting to, and
receiving calibrated force samples from Tindeq Progressor-compatible BLE force
gauges. `universal_ble` is the sole production transport.

This is an instrument communication library. It intentionally contains no
climbing tests, training protocols, force statistics, filtering, host-side
calibration math, logging, persistence, charts, or application framework.

> This independent project is not affiliated with, endorsed by, or certified
> by Tindeq AS. Tindeq and Progressor are used only to describe protocol
> compatibility.

## Status

The codec and client lifecycle are covered by deterministic automated tests.
Physical BLE interoperability has **not yet been tested** for this release.
Every device/platform row is tracked in
[`doc/compatibility.md`](doc/compatibility.md); do not treat a successful
build as hardware validation.

## Features

- Explicit permission, discovery, platform picker, connection, tare,
  calibration-and-save, start, stop, battery-voltage, disconnect, and disposal
  operations.
- Strict official Progressor UUID, command, and TLV handling.
- Immutable signed force samples in newtons plus raw uint32 device timestamps.
- Batched notification decoding with packet-order delivery.
- Typed lifecycle state, synchronous method failures, asynchronous errors, and
  bounded non-fatal diagnostics.
- One measurement consumer with bounded paused-subscription buffering and no
  history replay, filtering, aggregation, or implicit reconnect/start.
- Pure-Dart codec tests and fake-transport lifecycle tests that require no BLE
  permissions or hardware.

## Install

Until published, use a Git or local path dependency. After owner-approved
publication:

```yaml
dependencies:
  open_force_gauge_flutter: ^0.2.0
```

The package requires Dart 3.3+, Flutter 3.19+, and
`universal_ble >=3.4.2 <4.0.0`. Host applications still need the platform
permissions and entitlements in
[`doc/platform_setup.md`](doc/platform_setup.md).

## Usage

The application always chooses a device and when acquisition starts. Command
futures confirm only that the BLE operation completed; they do not prove that
the hardware finished taring or began/stopped acquisition.

```dart
import 'dart:async';

import 'package:open_force_gauge_flutter/open_force_gauge_flutter.dart';

Future<void> captureFor(Duration duration) async {
  final client = ForceGaugeClient();
  StreamSubscription<ForceSample>? samples;
  try {
    await client.requestPermissions(); // Call from an intentional UI action.
    final devices = await client.scan(timeout: const Duration(seconds: 5));
    if (devices.isEmpty) return;

    final selected = devices.first; // A real UI asks the user to choose.
    await client.connect(selected);
    samples = client.measurements.listen(
      (sample) => print(
        '${sample.newtons} N at raw ${sample.deviceTimestampUs} us',
      ),
      onError: (Object error, StackTrace stackTrace) {
        print('Measurement stream error: $error');
      },
    );

    await client.start();
    await Future<void>.delayed(duration);
    await client.stop();
  } on ForceGaugeException catch (error) {
    print('${error.code}: ${error.message}');
  } finally {
    await samples?.cancel();
    await client.dispose();
  }
}
```

On web, call `selectDevice()` directly from a button handler instead of using
background discovery; the browser picker is user-gesture gated and authorizes
the custom service.

## Force and time semantics

The wire float is a kilogram-force numeric value and is converted with exactly
`9.80665 N/kgf`. `ForceSample.kilogramForce` is only the inverse physical unit
conversion. Negative force and zero are preserved.

`deviceTimestampUs` is the raw unsigned 32-bit number of microseconds since the
device began its current measurement. It wraps after about 71.58 minutes and
may reset after Start. It is not wall-clock or host receipt time, and the SDK
does not invent continuity across sessions.

## Lifecycle notes

- `connect()` validates the service and characteristics and subscribes; it does
  not tare or start.
- `start()` moves to `startRequested`; the first valid sample moves to
  `streaming`. No sample is not automatically a disconnect.
- `tare()` does no host-side subtraction. Compatible firmware may suppress
  samples during tare and require another explicit Start.
- `calibrate(massKg)` accepts a positive finite known mass in kilograms, sends
  its float32 calibration point followed immediately by the non-blocking save
  command, and requires another explicit Start if acquisition was active.
- `stop()` closes the local sample gate before writing so late packets are not
  delivered as a new session.
- A paused measurement listener retains at most 512 samples by default, drops
  the oldest on overflow, and reports a summarized diagnostic when resumed.
- One client supports one gauge session and one active sample consumer.

See [`doc/architecture.md`](doc/architecture.md) and
[`doc/protocol.md`](doc/protocol.md) for the full contracts.

## Diagnostic example

The separate app under `example/` imports only this package for gauge access.
It provides explicit permission, discovery/picker, selection, connect,
disconnect, tare, calibration mass/save, start, and stop controls and displays
only the latest sample, raw timestamp, state, sample count, and latest
diagnostic status.

```sh
cd example
flutter run
```

It is a hardware diagnostic, not a training or data-logging application.

## Validation and release

Local and CI commands, hardware steps, known limitations, and owner decisions
are documented in [`doc/releasing.md`](doc/releasing.md) and
[`doc/compatibility.md`](doc/compatibility.md). Apache-2.0, the package name,
repository destination, and prerelease version are provisional until owner
approval.
