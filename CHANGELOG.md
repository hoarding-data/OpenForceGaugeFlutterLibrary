# Changelog

## 0.2.0 - 2026-12-15

- Added `calibrate(massKg)`, which validates and writes a positive finite
  float32 calibration mass followed by the non-blocking save command.

## 0.1.0-alpha.1

- Added the initial application-neutral Progressor-compatible client.
- Added `universal_ble` 3.4.2 production transport for discovery, selection,
  connection, service validation, subscription, writes, and teardown.
- Added strict single/batched force decoding, Newton conversion, raw uint32
  timestamps, tare/start/stop, and serialized battery-voltage query.
- Added typed states, errors, diagnostics, stale-session gating, and bounded
  paused-consumer buffering.
- Added a minimal multi-platform diagnostic example, protocol/lifecycle tests,
  CI workflows, platform setup, compatibility matrix, and release checklist.
- Physical-device interoperability remains pending and is not claimed.
