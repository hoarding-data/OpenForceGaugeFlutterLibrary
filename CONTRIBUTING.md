# Contributing

Keep changes inside the instrument-communication boundary. Training tests,
derived metrics, filtering, calibration, logging, persistence, charts, and
application state management belong elsewhere.

Before opening a change, run formatting, `flutter analyze`, `flutter test`, the
example checks, relevant platform builds, and `flutter pub publish --dry-run`.
Add independent golden vectors for protocol changes and fake-transport tests for
lifecycle changes. Never loosen frame validation or add proprietary commands
without a cited protocol source and hardware evidence.

Hardware reports must include device/firmware revision, host and OS, package and
`universal_ble` versions, exact steps, raw observations, and whether another
client reproduced the result. Do not present compilation or fake tests as BLE
interoperability.
