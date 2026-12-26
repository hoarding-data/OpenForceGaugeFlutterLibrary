# SDK architecture and lifecycle

`open_force_gauge_flutter` has three deliberately separate layers:

1. The pure-Dart Progressor codec owns UUIDs, command bytes, strict TLV
   validation, unit conversion, and immutable samples.
2. The internal transport interface owns scanning, platform selection,
   connection, discovery, subscription, writes, and disconnect events. Its only
   production implementation is `UniversalBleTransport` using
   `universal_ble`.
3. `ForceGaugeClient` owns one session, validates the profile, serializes
   state-changing operations, gates stale samples, correlates the one supported
   command response, and maps transport errors to stable SDK errors.

The package transmits calibration commands but does not own calibration math,
filtering, statistics, training protocols, workouts, UI, storage, or data
logging.

## State semantics

```text
disconnected -> connecting -> ready -> startRequested -> streaming
      ^              |          ^             |              |
      |              +----------+-------------+--------------+
      +----------------------- disconnect --------------------+
disconnected -> disposed
```

- `ready`: GATT was validated and notifications were subscribed.
- `startRequested`: the start write completed; no valid sample has arrived.
- `streaming`: at least one valid sample arrived after the latest start.
- `stop()` closes the local acceptance gate before writing, preventing late
  peripheral packets from leaking into the stopped session. If the write
  fails, the previous acquisition state is restored because device state is
  unknown.
- `tare()` is an instrument command only. After a successful tare write during
  acquisition, local acceptance closes and state returns to `ready`; the
  application chooses when to start again.
- `calibrate()` validates a known mass, sends calibration then save as ordered
  writes, closes local acceptance after the calibration write, and returns an
  acquiring client to `ready`.
- Reconnect never resumes acquisition implicitly.

## Concurrency and ownership

One client owns at most one gauge session and one scan. State-changing calls are
serialized by rejection: a conflicting call fails with
`operationInProgress`. The production adapter checks for an existing global
`universal_ble` scan and refuses to start, rather than stopping an unrelated
application scan. It uses device/service/characteristic-scoped streams and does
not replace plugin callbacks or disconnect other devices.

## Streaming policy

Measurements have one active consumer, no history replay, and no SDK-side
throttling. Sequential consumers are allowed. A paused consumer has a bounded
queue (512 samples by default). When full, the oldest queued sample is dropped;
the retained samples stay ordered and a summarized local-overflow diagnostic is
emitted on resume. With no listener, samples are not retained.

This policy bounds SDK-owned storage. BLE notifications themselves are not
guaranteed lossless, and the library does not infer radio loss from timestamps
or sample rate.
