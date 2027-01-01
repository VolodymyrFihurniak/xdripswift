# Sibionics GS1 Pro

xDrip4iOS can read the Sibionics GS1 Pro sold in mainland China directly over Bluetooth, without the
manufacturer's app.

**Nothing in this driver has been tried on a real sensor or a phone.** It compiles and passes its tests only
if the CI says so. It is a port of [Glucy](https://github.com/ctqvva/Glucy) (formerly JugglucoNG),
`drivers/sibionics/SibionicsGs1Pro*` (GPL-3.0, commit `777bbc43a50b6a1cb8305020203b7487d09a2006`; protocol
notes in its `docs/sibionics-gs1pro-protocol.md`), and Glucy marks its own driver experimental. Its notes
record tests on one real sensor: the authentication, the model name and address format, a never-started
sensor refusing its history until it is started, and one record a minute with the sensor's own value every
fifth one.

## Where

Devices → **+** → Sibionics → **Sibionics GS1 Pro**. A notice explains the preparation, then **Scan** lists the
nearby sensors with their signal strength and connects to the one you tap. A GS1, a GS3 China and other
devices with the same Bluetooth service can appear too (Sibionics 2 transmitters are left out), so pick the
sensor you just applied. A wrong pick ends with "The device is not a GS1 Pro sensor" or a refused
authentication; delete that device and scan again.

The device screen shows the Bluetooth name, the sensor address, the model, the package label, the session
start, the rated end (14 days), the last reading, the battery and the last link problem.

## Before you scan

1. Close the manufacturer's app. A sensor talks to one phone at a time.
2. A sensor that was already started is read at once; nothing else is needed.
3. A sensor that was **never started** is started by this app only after you scan the label on its
   package (device screen → **Package label**). The code on the label sets the factory sensitivity.
   **Starting a sensor cannot be undone.** A label of another sensor is not accepted.

## What it does

- Reads the model, serial number and battery level. The sensor address the protocol needs comes from
  Device Information `2A25` (or from the advertisement); iOS does not give the Bluetooth address.
- Authenticates on `FF31` / `FF32` with the Chinese key, then the European key (frames encrypted with
  AES-128 in OFB mode), then the Chinese key without encryption.
- Reads the sensor's clock, starts a never-started sensor when the label allows it, asks for every record
  after the last one stored and then takes the records the sensor pushes every minute.
- **The value is the sensor's own.** Every fifth minute it gives a value for display; between those the app
  takes the current reading plus the same correction. There is no algorithm in the app and no warm-up
  wait; warm-up records without a value are skipped. xDrip computes the trend itself from the readings.
- A fingerstick entered with the calibration button shifts the value inside the app
  (`FactoryValueXDripCalibrator`, see "Calibration of direct sensors" in `CLAUDE.md`). Nothing is written to
  the sensor.
- A link with no page for 180 seconds is hung up and reconnected.

## Limits

- The record times are the sensor's start time plus one minute per record. If the sensor's clock is ahead of
  the phone's, all times are moved back so that the newest reading is not in the future.
- When the phone clock is set back, the new records are held until the time catches up, then fetched again.
- A correction the sensor makes later to a value xDrip already has is not applied there, because xDrip does
  not rewrite stored values.
- The sensor's very first record (index 0) is never used, as in the reference.
- There is no scan for the advertisement while reconnecting: iOS keeps a pending connection by the stored
  identifier.

## Where the code is

| What | Where |
| --- | --- |
| Commands, frames, the package label | `xDrip/BluetoothTransmitter/CGM/SibionicsGs1Pro/SibionicsGs1ProProtocol.swift` |
| Handshake, times, values, per-sensor state | `.../SibionicsGs1ProSession.swift` |
| Bluetooth connection | `.../CGMSibionicsGs1ProTransmitter.swift` |
| Which value of a record counts | `.../SibionicsGs3/SibionicsGs3Session.swift` (`SibionicsGs3StoragePolicy`, shared with GS3 China) |
| Core Data entity | `SibionicsGs1Pro` in model `xdrip v49 SibionicsGs1Pro` |
| Tests | `xDrip Tests/SibionicsGs1ProTests.swift` |

`tools/sibionics_gs1pro_reference/run.py <Glucy clone>` runs Glucy's own GS1 Pro code on the JVM and prints
the vectors the Swift tests use.
