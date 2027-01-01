# Sibionics GS3 China

xDrip4iOS can read the Sibionics GS3 sold in mainland China directly over Bluetooth, without the
manufacturer's app. This is **not** the international GS3 (the US one included): that one is added as
**Sibionics GS3** and runs on the protocol the app already has, see
[Sibionics troubleshooting](sibionics2-troubleshooting.md#sibionics-gs3).

**Nothing in this driver has been tried on a real sensor or a phone.** It builds and passes its unit
tests in CI, which is all that has been checked. It is a port of
[Glucy](https://github.com/ctqvva/Glucy) (formerly JugglucoNG),
`drivers/sibionics/SibionicsGs3*` and `SibionicsGs1ProStoragePolicy.kt` (GPL-3.0, commit
`689735cd0e8fdeb8b3a85e1f2a74df9dfd6a76d8`; protocol notes in its
`docs/sibionics-gs3-cn-protocol.md`). The protocol comes from static analysis of the vendor app.
Glucy's notes record one real sensor (2026-12-18) confirming the sensor address format, the
authentication, the record layout, the page requests and pages split over a 23-byte MTU. The rest,
including activating a new sensor and the older V2 path, is not confirmed there.

## Where

Devices → **+** → Sibionics → **Sibionics GS3 China**. A notice explains the preparation, then **Scan**
lists the nearby sensors with their signal strength and connects to the one you tap. A Sibionics 1 or
an international GS3 advertises the same Bluetooth service, so it can appear in the list too: pick
the sensor you just applied. Another sensor picked by mistake ends with a refused authentication or a
timeout; delete that device and scan again.

The device screen shows the Bluetooth name, the sensor address, the protocol (V3 or V2), the session
start, the rated end, the last reading, the trend the sensor reports and the last link problem.

## Before you scan

1. Close the manufacturer's app. A sensor talks to one phone at a time.
2. A sensor that was never started is started by this app when it connects (it sends the binding and
   activation commands). **This cannot be undone.** A sensor that was already started is only read.
3. A sensor bound to another account may refuse the activation step; the device screen then says so.

## What it does

- Reads the sensor's address from Device Information `2A25` (or takes it from the advertisement).
  The protocol uses it as the identity; iOS does not give the Bluetooth address.
- Authenticates on `FF31` / `FF32`. The newer V3 (AES-128 in OFB mode) is tried first, then V3 without
  encryption, then the older V2 (RC4).
- Reads the sensor's clock, starts a new sensor, asks for every record after the last one stored and
  then takes the records the sensor pushes every minute.
- **The value is the sensor's own.** Every fifth minute it gives a value for display; between those
  the app takes the current reading plus the same correction. There is no algorithm in the app, no
  label code and no warm-up wait. The sensor's trend is only shown on the device screen; xDrip
  computes its own from the readings.
- Rated life 14 days (shown as **Rated end**); the app counts 14 days and 36 hours, as Glucy does.
- A fingerstick entered with the calibration button shifts the value inside the app
  (`FactoryValueXDripCalibrator`, see "Calibration of direct sensors" in `CLAUDE.md`). Nothing is
  written to the sensor.
- A link with no page for 180 seconds is hung up and reconnected.
- When the phone clock is set back, records dated more than two minutes in the future are not stored
  until the time catches up.

## Limits

- A correction the sensor makes later to a value xDrip already has is not applied there, because
  xDrip does not rewrite stored values.
- History that arrives later is stored about every three minutes, as for Sibionics 1 and 2; live
  readings are stored every minute.
- There is no scan for the advertisement while reconnecting: iOS keeps a pending connection by the
  stored identifier.

## Where the code is

| What | Where |
| --- | --- |
| Frames, ciphers, parsing, sensor address | `xDrip/BluetoothTransmitter/CGM/SibionicsGs3/SibionicsGs3Protocol.swift` |
| Handshake, times, values, per-sensor state | `.../SibionicsGs3Session.swift` |
| Bluetooth connection | `.../CGMSibionicsGs3Transmitter.swift` |
| Core Data entity | `SibionicsGs3` in model `xdrip v48 SibionicsGs3` |
| Tests | `xDrip Tests/SibionicsGs3ProtocolTests.swift`, `SibionicsGs3SessionTests.swift` |

`tools/sibionics_gs3_reference/run.py <Glucy clone>` runs Glucy's own GS3 tests unchanged on the JVM and
prints the vectors the Swift tests use.
