# Host application platform setup requirements

The package delegates runtime permission timing to the application through
`requestPermissions()`. The diagnostic example includes the configuration
below. These requirements come from `universal_ble` 3.4.2.

## Android

Add `BLUETOOTH_CONNECT`, `BLUETOOTH_SCAN` with `neverForLocation`, legacy
`BLUETOOTH`/`BLUETOOTH_ADMIN`, and location permissions capped at the Android
versions that require them. Copy the exact declarations from
`example/android/app/src/main/AndroidManifest.xml`.

The adapter requests no fine-location permission on Android 12+. Android 11
and older require location for BLE scanning when declared. The adapter enables
legacy advertisements because ESP32 devices commonly advertise that way.

## iOS

Add `NSBluetoothAlwaysUsageDescription` and the legacy
`NSBluetoothPeripheralUsageDescription` usage string as documented by
`universal_ble`. Background mode is not required and is not enabled by this
package. The SDK uses ordinary CoreBluetooth scanning on iOS. Version 3.4.2's
Swift package requires an iOS deployment target of at least 13.1; the example
is configured accordingly.

The public `selectDevice()` deliberately targets the Web picker. The iOS 18+
AccessorySetupKit route in `universal_ble` requires host-owned picker image
assets and Info.plist identifiers, which cannot be configured generically by a
library. Use `scan()` on iOS for this release.

## macOS

Add the same usage descriptions and enable
`com.apple.security.device.bluetooth` in both debug/profile and release
entitlements. Without the entitlement, availability reports unsupported.

## Windows

A Bluetooth 4.0+ adapter is required. Packaged Windows applications must
declare the `bluetooth` and `radios` capabilities as required by
`universal_ble`. A Windows compile is not evidence of a functioning adapter.

## Linux

BlueZ and a Bluetooth 4.0+ adapter are required. Snap packaging must connect
the `bluez` plug. Runtime BLE tests depend on the host D-Bus/BlueZ setup.

## Web

Use a secure context and a browser with Web Bluetooth. Call `selectDevice()`
directly from a user gesture; it supplies the Progressor service as an optional
service so GATT access is authorized. Browser device IDs are opaque and may be
session-scoped. Background discovery is not claimed.
