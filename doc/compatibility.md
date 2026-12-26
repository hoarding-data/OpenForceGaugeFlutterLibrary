# Device compatibility and validation status

Automated codec and fake-transport behavior is verified. Compiling an example
does not establish radio interoperability. No physical BLE hardware was
available during this implementation, so all device rows remain pending.

| Device | Host | Core flow | Status |
|---|---|---|---|
| OpenForceGaugeBLE 0.1 simulated backend | Android | scan/connect/start/sample/stop/disconnect | CODEC AUDITED; BLE NOT TESTED |
| OpenForceGaugeBLE 0.1 ESP32-C3/HX711 | Android | core flow, tare, calibrated force | CODEC AUDITED; BLE NOT TESTED |
| OpenForceGaugeBLE 0.1 ESP32-C3/HX711 | iOS | core flow, tare, reconnect | CODEC AUDITED; BLE NOT TESTED |
| Genuine Tindeq Progressor | available host | core flow and battery voltage | NOT TESTED |
| Crimpdeq standard profile | available host | core flow | NOT TESTED |
| BigBanger MicroPython | available host | core flow | NOT TESTED |
| BigBanger Rust | available host | strict frame compatibility | NOT TESTED; see protocol discrepancy |
| Compatible device | macOS/Windows/Linux/Web | per-platform core flow | NOT TESTED |

## Hardware-in-the-loop checklist

Record device/board, firmware tag and commit, host model, OS/browser version,
Flutter version, resolved `universal_ble` version, SDK commit, date, and raw
observations for every run.

1. Calibrate the peripheral using its documented local workflow or the
   client's `calibrate(massKg)` command, where the firmware supports opcodes
   `0x69` and `0x6a`.
2. Grant permissions, discover or pick the device, select it explicitly,
   connect, and verify `ready` only after subscription.
3. Start with a known synthetic source where available. Compare signed values,
   exact timestamps, batching, and Newton conversion with an independent BLE
   client.
4. Run for at least 60 seconds and then a longer session. Compare received
   counts with peripheral emitted/drop counters without claiming radio
   losslessness.
5. Stop and verify no more public samples. Start again. Tare unloaded as a
   separate action, wait according to firmware behavior, then start explicitly.
6. Disconnect/reconnect, power-cycle, move out of range, cancel connection, and
   deny/re-enable permission. Check for stale or duplicate callbacks.
7. Repeat on physical Android and iOS separately. Test every claimed desktop or
   browser environment independently.

Do not update a row to verified based only on codec fixtures, a platform build,
or the owner-reported Arduino peripheral validation.
