# Progressor protocol profile and provenance

Research was performed on 2026-12-11. The codec is independently implemented
from the public wire specification; no third-party client source was copied.

## Sources and revisions

- [Tindeq Progressor API](https://tindeq.com/progressor_api/), including all
  five embedded diagrams and the linked `progressor_client.py` archive. The
  public archive is dated 2021-01-18 and does not state a redistribution
  license, so it was used only to corroborate behavior.
- `universal_ble` 3.4.2, upstream commit
  `555eb920be1d4b6567252237431185ec4b6bff42`, BSD-3-Clause.
- [crimpdeq-app](https://github.com/crimpdeq/crimpdeq-app), commit
  `1dc6a338b7b646d2e5c9db85f8ccae677a442af7`, Apache-2.0.
- [Grip Connect](https://github.com/Stevie-Ray/hangtime-grip-connect), commit
  `67f9ae7eb884b398508367c70593194aa15470f7`, BSD-2-Clause.
- [BigBanger](https://github.com/FilMarini/bigbanger), commit
  `bca2b8dc008cdf97ff072d3ec6766b467f860852`, Apache-2.0.
- Companion OpenForceGaugeBLE `0.1.0-alpha.1`, local commit
  `8ad600ca169cd689d42f2fa8eb9c9b6ff5526371`, Apache-2.0. Its codec source,
  native golden tests, server implementation, protocol document, and
  validation record were inspected. It emits exact 10-byte, single-sample
  frames and exact 6-byte battery responses; physical Flutter interoperability
  remains untested.

## Verified GATT contract

| Attribute | UUID | Required property |
|---|---|---|
| Primary service | `7e4e1701-1ea6-40c9-9dcc-13d34ffead57` | primary service |
| Data point | `7e4e1702-1ea6-40c9-9dcc-13d34ffead57` | Notify |
| Control point | `7e4e1703-1ea6-40c9-9dcc-13d34ffead57` | Write or Write Without Response |

The client listens before enabling notifications and subscribes before any
command is sent. It prefers a write with ATT response when the characteristic
supports it, otherwise it uses Write Without Response. ATT completion confirms
transport of the command only, never completion of the instrument action.

## Commands implemented

The official diagram says the length and value fields exist only when a command
has input. The standard commands below are one opcode byte. The companion
OpenForceGaugeBLE calibration extension uses the documented five-byte `0x69`
form and one-byte `0x6a` save command.

| Opcode | Bytes | Meaning | Public operation |
|---|---|---|---|
| `0x64` | `64` | tare | `tare()` |
| `0x65` | `65` | start weight measurement | `start()` |
| `0x66` | `66` | stop weight measurement | `stop()` |
| `0x69` | `69 <float32_le kg>` | collect calibration point | `calibrate(massKg)` |
| `0x6a` | `6a` | save calibration | sent by `calibrate(massKg)` |
| `0x6f` | `6f` | sample battery voltage | `readBatteryVoltage()` |

Shutdown, peak/RFD, sleep, firmware/device ID, device error, DFU, and other
implementation-specific extension commands are intentionally not exposed.

The calibration mass must be positive, finite, and representable as a float32.
`calibrate()` writes `0x69` and then `0x6a` in order. Neither command has a
response, so completion confirms the BLE writes only, not device-side point
collection or persistence.

## Notification framing

Each BLE notification is one complete TLV frame:

```text
response_code:u8 | payload_length:u8 | payload[payload_length]
```

The decoder requires the declared and actual lengths to match exactly. It does
not reassemble or concatenate notifications and rejects trailing bytes.

### Weight response (`0x01`)

The payload is one or more 8-byte records:

```text
force_kgf_numeric:float32_le | timestamp_us:uint32_le
```

The official table calls the float “Weight”; its Python example labels it kg,
and all reviewed implementations interpret it as the kilogram-force numeric
value. The SDK converts it with exactly `9.80665 N/kgf`. Negative values and
duplicate timestamps are preserved. NaN and infinity are rejected. If any
record in a frame is invalid, the whole frame is rejected atomically.

The timestamp is the unsigned number of microseconds since measurement began,
not a host receipt time or Unix time. Its raw 32-bit value wraps after about
71.58 minutes and may reset on a new Start. The SDK deliberately performs no
unwrapping across starts, stops, or connections.

Golden vectors:

- `01 08 00 00 20 41 d4 30 00 00` → 10 kgf, 12,500 µs,
  98.0665 N.
- `01 10 00 00 20 41 d4 30 00 00 00 00 00 c0 a8 61 00 00` →
  10 kgf at 12,500 µs, then -2 kgf at 25,000 µs.

### Command response (`0x00`)

The response code does not include a request ID. `readBatteryVoltage()` is
therefore serialized with all state-changing operations, accepts exactly one
4-byte little-endian unsigned millivolt payload, and clears its correlation
slot on timeout. A late response is reported as unsolicited and never reused.

### Other responses

- `0x04` with zero payload is exposed only as a low-power diagnostic.
- `0x02`, `0x03`, and unknown well-formed response codes are ignored with a
  bounded unsupported-frame diagnostic and never become force samples.
- Malformed frames emit a typed asynchronous error and diagnostic, not a sample
  or application crash.

## Reference discrepancies

- The old official Python example iterates to the received buffer length and
  does not enforce the TLV length byte. This SDK follows the official TLV
  diagram and rejects inconsistent frames.
- Current Crimpdeq and Grip Connect code support many nonstandard calibration
  and metadata extensions. They are outside this package's instrument-data
  boundary and are not assumed to exist on genuine devices.
- The reviewed BigBanger MicroPython path emits exact 10-byte weight frames.
  Its Rust `DataOpcode::to_bytes()` currently returns a fixed 14-byte buffer
  while declaring an 8-byte payload. If all 14 bytes are notified, that frame
  is nonconforming and this strict decoder rejects it. BigBanger Rust
  interoperability is therefore explicitly unverified.
- The brief reports multi-sample OpenForceGaugeBLE frames, while the reviewed
- OpenForceGaugeBLE v0.1 emits one sample per notification. Batching remains
  supported because the official payload length and clients permit repeated
  8-byte records, but physical validation with a batching peripheral is
  pending.
