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

Not verified: that the sensor accepts a pending connect from the background (xDrip4iOS users report it does). If the problem remains, `xdriptrace`
logs show it: look for `Libre 2 asked iOS to connect`, `didConnect`, `Libre 2 link ended:` and `centralManagerDidUpdateState`.

## Replaced sensor: the log-confirmed cause of "Connecting..." (10 Dec 2026)

The owner then sent three debug-level traces (7 to 10 Dec). They show that the three points above were **not** what kept the screen on
"Connecting...", and that the background connection itself works:

- 119 disconnects in three days, **every one followed by an automatic reconnect in the background** (median 54 s, longest about 20 minutes).
- The sensor ended on 9 Dec ~20:43. The new sensor was scanned by NFC on the **same device entry** (22:49, 00:30, 09:11, 11:47, 11:50), but the
  entry stayed bound to the old sensor's Bluetooth identity (name `E0315D31863B`, iOS peripheral `214FC33D...`). Every time the log says
  `retrievePeripherals ... trying to connect` to that old identifier, and after the NFC success `startScanning, status connecting` or `peripheral
  is currently connecting, will not start scanning`: the scan for the new sensor never started. Even with a scan, `didDiscover` ignores every
  peripheral whose identifier differs from the stored address ("stored address does not match peripheral address, ignoring this device"). The
  replacement sensor advertises another name (`E0315D7E3586`) and gets another iOS identifier, so it could never be reached from the old entry;
  16 hours of "Connecting..." followed. The screenshot's "Disconnected at 00:30" is the old sensor's last disconnect.
- Removing the device and adding it again worked at once: NFC at 16:41:19, the sensor discovered at 16:41:35 (it needs about 16 s to start
  advertising), frames every minute with the app in the background, reconnects in the background afterwards.
- The add flow scans without a service filter, so it only runs while the app is in front: on 9 Dec the scan ran for 13 s, the app was suspended and
  nothing was found. The old success message said "just wait", which invites leaving the app.

What changed (this is what fixes the report; the pending connect above only keeps a known sensor connected):

- `Libre2SensorIdentity.storedPeripheralBelongsToAnotherSensor` compares the Bluetooth name stored for the entry (`storedBluetoothName`, the name the
  sensor advertised when the entry last connected) with the name the NFC scan expects (`nfcScanExpectedDevice`): the whole MAC name for 7F sensors,
  the last nine characters of "ABBOTT" + serial for the others (as `connectedDeviceMatchesScannedSensor`). No name known = nothing is dropped.
- When they differ, `startBLEScanning` calls `lookForReplacementSensor`: the stored identity is dropped (`disconnectAndForget`) and the sensor is looked
  for by its name, like a new device. The same entry (alarms, settings) is kept.
- `BluetoothPeripheralManager.adoptReplacementLibre2Identity` stores the new address and name in the entry when it connects
  (never an address that another entry has), so the next start of the app binds the transmitter to the new sensor. The status rows kept for the old
  address are cleared.
- The message after a successful scan now says to keep the screen open and the phone unlocked until "Connected" (a new sensor can take up to a minute
  to appear).
- Test numbers: `tools/libre2_sensor_identity_reference.py` (`Libre2SensorIdentityTests`).

Not verified: that iOS never shows a **known** sensor (same name) under a new peripheral identifier; that case is not handled (it looks the same in the
log as before: `stored address does not match peripheral address`). Until a build with this change is tried with a replaced sensor, the workaround is to
remove the device and add it again, and to keep the app open for about a minute.

## NFC goes first (24 Dec 2026)

Owner report: on a first connection a Bluetooth search appeared before anything was scanned, then "Sensor Scan Failed", and only the next attempt
could scan. **Never compiled or tried on a phone** (CI is the first compiler; no device test).

What was wrong, from the code and the traces of 9 and 10 December:

- Connect on a saved Libre 2 entry creates a new transmitter with the stored address. The base class connects to that address as soon as Core
  Bluetooth is ready, 10 ms after the NFC session was asked for and before the NFC sheet was even up (`retrievePeripherals ... trying to connect` in
  the trace), to what was by then the old sensor. The screen showed "Connecting..." and "Stop Scanning" although nothing had been scanned.
- In the add flow the button read "Scanning" as soon as it was tapped, before the Libre-app notice was answered and before any scan.
- On a first use the Bluetooth permission prompt is raised by creating the central manager, at the same moment as the NFC session (not seen in a
  trace; a session started under a system prompt cannot work).
- The NFC scan itself failed on the first loss of contact: connecting and reading the system info were retried, reading the memory and enabling
  streaming were not. All 8 failed scans in the traces end with `Tag connection lost` / `Tag is not connected` in one of those two steps.

What changed:

- `Libre2NFCScanGate`: a user-requested scan holds Bluetooth back until the NFC session has ended. The session starts when Core Bluetooth has
  reported its state (on a first use: after the permission prompt). Nothing connects or scans meanwhile: the power-on connect
  (`connectsToStoredPeripheralOnPowerOn`), `connectWithoutNFC`, `refreshConnectionIfNeeded`, `reconnectAfterDisconnect`; a connect already asked for
  is taken back (`cancelConnectionRequest`). Reconnects that no user request started (app launch, background) are not affected.
- `LibreNFC.retryingTagRequest`: reading the memory blocks and enabling streaming are tried up to 10 times, reconnecting the tag in between, and
  a session that cannot be created is reported as a failed scan.
- The device screen says "NFC scan needed" while the scan runs, instead of "Connecting..." or "Scanning".

Also fixed while reviewing the Libre 2 code: `maxSensorAgeInDays()` only knew the sensor type from an NFC scan of the same app run, so after a
restart of the app the two sensor expiry reminders were cancelled and Sensor management showed no lifetime until the next scan. It now falls back to
the stored patch info (`knownSensorType`).

Not verified: how iOS behaves with an NFC session under the permission prompt; that a reconnected tag answers again after `Tag connection lost`
(DiaBLE retries without reconnecting).

With upstream 7.4.0 the add flow is the Libre setup screen, which scans by NFC before there is a transmitter. The gate matters there for Connect on a
saved entry that has no Gen 2 pairing, the one path where the transmitter runs the NFC scan itself. `readLegacyFRAM` and enable streaming have the
retries; the Gen 2 pairing commands and the activation command are sent once, as upstream sends them.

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
