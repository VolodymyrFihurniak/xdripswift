# Libre 2 / 2 Plus: connection in the background and sensor status

**Uncompiled, never tried on a phone or a sensor.** CI is the first compiler. Written after the owner's report (December 2026): the Libre 2
showed "Connecting..." and only connected while its device screen was open.

## Connection

What went wrong, found by reading the code (no trace log of the case was available):

- The base class `BluetoothTransmitter` calls the overridable `startScanning()` by itself where it starts over: the `connect()` fallback, a connect
  attempt that did not finish within 5 s (`stopConnectAndRestartScanning`), and a disconnect that is not followed by a reconnect.
- `CGMLibre2Transmitter` overrides `startScanning()` with the user's **NFC scan**. Called by the base class after a timeout it did nothing (the NFC
  sheet is created once, `libreNFC != nil` afterwards), so the transmitter stayed idle while the device screen kept saying "Connecting...".
- After a successful NFC scan the connection was made by a **scan without a service filter**. iOS delivers such a scan only while the app is in front
  with the screen on, which is what "only works while the page is open" looks like.

What changed:

- `BluetoothTransmitter.restartScanning()` (default `startScanning()`) is what the base class calls at those three places. The Libre 2 overrides it
  and never starts NFC from it.
- `BluetoothTransmitter.requestConnectionToStoredPeripheral()` asks iOS for a pending connect to the stored peripheral
  (`retrievePeripherals`). Such a request has no time limit and survives the app being in the background or suspended. Only a sensor that never
  connected (no stored peripheral) is looked for with a scan. Scan and pending connect are never mixed: a scan hit on a peripheral that is already
  `.connecting` makes the base class call `didConnect` itself.
- After the NFC scan (`startBLEScanning`) a known sensor gets the pending connect, not a scan.
- `refreshConnectionIfNeeded(reason:)` asks again when the sensor is not connected and the last attempt is a minute old
  (`Libre2ConnectionRefresh`). It runs when the app comes to the foreground (`RootApplicationCoordinator`) and when the Libre 2 device screen opens.
- Traces (category `CGMLibre2`): "asked iOS to connect to the stored sensor (<trigger>)", "no stored sensor to connect to, scanning", "not connected,
  asking again".

Not verified: that the sensor accepts a pending connect from the background (xDrip4iOS users report it does), and what happens if iOS gives the
sensor a new peripheral identifier (the stored address would never match, as with the old scan). If the problem remains, `xdriptrace` logs show it:
look for `Libre 2 asked iOS to connect`, `didConnect`, `Libre 2 link ended:` and `centralManagerDidUpdateState`.

## Sensor status (LibreLink / JugglucoNG style)

Device screen > Sensor status, and the last link problem. Rules follow JugglucoNG's legacy sensor error (`SensorGlucoseData.setSensorError`,
`hasSensorError`, `isScanNeeded`, warm-up rule in `libre2.cpp`); `Libre2SensorHealth` at the end of `Libre2BLEUtilities.swift`, numbers from
`tools/libre2_sensor_health_reference.py`.

`Libre2BLEUtilities.parseBLEData` names what a frame was (`Libre2FrameOutcome`): valid, no current value, implausible value (> 3000), repeated
values (expired sensor), and `undecryptable` (CRC failure after decryption, counted by the transmitter).

| Status | When |
|---|---|
| Sensor ended | the sensor's age reached its wear time (`LibreSensorType.maxSensorAgeInDays`) |
| No signal | the last packet is 10 minutes old (an old error is never shown as current) |
| Scan the sensor again | 3 frames in a row that cannot be decrypted (fork choice: JugglucoNG asks after one) |
| Sensor error | 3 frames without a usable value in one episode, not counted during the first 60 minutes |
| Replace sensor? | the episode lasted 10 minutes (decided when a frame arrives) |
| Sensor warming up | age under 60 minutes |
| Sensor OK | at least one valid reading and none of the above |

An episode starts with the first frame without a value; a pause of 10 minutes between two such frames starts a new one; a valid reading clears it.

- The status of the running transmitter is shown; after a restart the last stored status (UserDefaults, `Libre2DeviceStatus`) is shown with the age of the newest packet. The packet time is stored with every frame, and a stored status whose newest packet is 10 minutes old or older is shown as "No signal" (`restoredSensorStatus`), as the live status would be; a finished sensor stays finished.
- Tapping a problem status explains it.
- **Last link problem**: a link that the watchdog had to end (no frame for 150 s) or that ended without any frame; cleared by the next valid reading.
  A link that delivered frames and was then dropped by the sensor is normal and not shown.
- The existing sensor health banner (Home, after 3 hours) is fed with a temporary Libre sensor issue while the status is Sensor error or Replace
  sensor?, and "recovered" by a valid reading. **Never a terminal failure**: that raises an alarm and stays until a new sensor, while this status is
  a guess from frames that a valid reading clears (as in JugglucoNG).
- A new sensor (new serial from the NFC scan) resets the status.

Not ported: JugglucoNG's numeric BLE status codes, the "loss of signal" notification, the 120 s connect timeout that tears down a silent connect.
