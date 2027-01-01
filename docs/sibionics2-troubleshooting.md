# Sibionics 2 troubleshooting

## Add a sensor

1. Open Devices and add Sibionics 2.
2. Start scanning and keep the iPhone near the sensor.
3. Choose the matching nearby sensor by its Bluetooth name and signal level.
4. Keep the app open while it connects and requests readings.

Only advertisements that match the Sibionics 2 name pattern and FF30 service are listed. If the list stays empty, confirm Bluetooth is enabled, move the iPhone closer, and restart the scan.

## Connected, but no glucose

Check the Sibionics 2 device logs for FF31 notifications, handshake responses, parsed reading indices, and the reading processor cursor. The saved cursor advances only through contiguous history so the exact algorithm can replay missing minutes. The replay target is saved with the processor state and restored after an app restart.

Sensitivity is inferred from a short code when the BLE name contains one. If the name does not carry that value, xDripSwift uses the existing 1.44 fallback. Some sensors may have a different individual sensitivity; verify displayed values against the sensor official reader during testing.

## FF31 acknowledges the request but no readings arrive

A V120 `FF31 response=8` confirms the command exchange, not glucose delivery. If the link drops and repeats without any `FF31 readings` log entry, open the saved Sibionics 2 device and enter its **Bluetooth address** from a trusted Android device log. This is the six-byte BLE MAC (for example `C7:71:B0:D1:5B:32`), not the sensor serial, the iPhone peripheral UUID, or the factory sensitivity. Saving the address reconnects automatically and uses it in the next authentication packet; clearing it restores the zero-address fallback. The address is specific to that device and is removed when the device is deleted.

For a controlled comparison, pause the Android app's sensor connection while the iPhone connects. Export a trace that includes `authentication address source`, `FF31 response`, and the first `FF31 readings` or the next disconnect. The sensor session and calibration screen remain empty until valid readings reach the CGM pipeline. If readings arrive but the exact stock algorithm still requests early history, let the history replay continue; the factory sensitivity setting is separate from Bluetooth authentication.

## Authentication retries

FF32 commands use acknowledged writes whenever the characteristic supports them. The 26-byte V120 authentication packet is longer than the default 20-byte BLE payload, and iOS only splits acknowledged writes, so an unacknowledged auth packet can be lost without an error.

If authentication draws no response within 5 seconds, the next registration key group is tried, as in JugglucoNG: Sibionics 2 tries the Eco key first, then the EU (Sijoy) and Hematonix keys; Sibionics 1 starts with the EU key. The trace logs the key group with `authentication address source`. A later handshake step that is not answered within 15 seconds restarts authentication, up to twice per connection. When the sensor sends the plain V120 authentication marker, a new handshake is started.

## Automatic Bluetooth address

iOS does not expose a peripheral's BLE MAC address, and the private CoreBluetooth selectors used earlier are absent on current iOS versions, so detection always fell back to the zero address. The address is now collected from sources a sensor can publish:

- the advertisement manufacturer data, after its 2-byte company identifier, in both byte orders;
- the Device Information System ID (`2A23`) when it is built from the address with an inserted `FFFE`;
- the Device Information serial number (`2A25`). Sibionics 2 publishes the six raw address bytes there, least significant first: `32 5B D1 B0 71 C7` is address `C7:71:B0:D1:5B:32`.

Authentication waits up to 3 seconds for Device Information so the published address is used in the first session.

The sensor accepts any address at authentication, so these values are unverified candidates. Each connection tries one: the detected address first, then the candidates, then the zero address. A connection that ends without glucose readings moves to the next candidate, unless it is too short to tell (see below); an address that already produced readings is only left after three such connections in a row. The first one that produces readings is saved as the detected address and shown as such on the device screen. A Chinese Sibionics 1 answers each request with whether it accepts the address, so there a refused address is replaced at once. A manual **Bluetooth address** always takes priority and is never rotated.

If detection still fails, export a trace and look for `advertisement manufacturer data`, `device information 2A23`/`2A25` and `authentication address source`. Those lines show what the sensor publishes, which is needed to add another source.

## Readings cadence

There is no polling setting. V120 sensors (Sibionics 2 and EU Sibionics 1) stream on their own after the handshake, as in JugglucoNG. Chinese Sibionics 1 firmware only answers requests, so it is asked once a minute while connected and every 30 seconds until its first page. A session that stays connected but delivers no readings for 3 minutes is reconnected.

The standard Battery Service level is read at each connection and every 6 hours while streaming.

## Calibration methods

xDrip+ uses xDrip's own weighted calibration. The other methods are shown by name only; they are ports of JugglucoNG's `CalibrationMath`, which its Sibionics driver applies to the stock value through the integrated calibration lane:

- **Weighted regression** (default): recency-weighted regression, slope 0.65–1.35, with a small pull towards the nearest fingerstick.
- **Median slope**: Theil-Sen style median over the twelve fingersticks nearest in time.
- **Robust regression**: Huber-style reweighting that discounts outlying fingersticks.
- **Elastic interpolation**: a local fit weighted by glucose proximity, blended with the robust trend.
- **Adaptive ensemble**: a weighted blend of the four above.

One fingerstick is always a plain offset. **Calibration weighting** (Fresh, the JugglucoNG default; Balanced; Stable) sets how quickly older fingersticks lose influence. Since JugglucoNG's November 2026 fixes the fit gives the same value whether xDrip shows mg/dL or mmol/L (before, the nearest fingerstick pulled about ten times harder in mmol/L), and a new fingerstick no longer makes the value jump when it becomes the nearest one. Only fingersticks taken at or before a reading affect it.

## Sibionics 1 specifics

Sibionics 1 covers three JugglucoNG product lines, told apart at runtime:

| Line | Protocol | Stock algorithm | Fallback sensitivity |
|---|---|---|---|
| EU (Sijoy key) | V120 | V116A | `YMWD016F` → 1.58 |
| Hematonix | V120 | V116A | `YEZ1450H` → 1.47 |
| Chinese GS1 CN | AA55 | V115G | `GEPD802J` → 1.27 |

- The protocol is probed on first connection: an AA55 echo or data confirms Chinese; no answer, or the V120 marker, switches to V120. The result is saved per sensor.
- V120 authentication tries the Sijoy, Hematonix and Eco keys. The group that produces readings is saved and leads later connections; it also selects the Hematonix fallback sensitivity.
- Factory sensitivity follows JugglucoNG: the short code from a scanned sensor label, else the one derived from the Bluetooth name, then the line's fallback token, then 1.27. The 14-character probe decoder is Sibionics 2 only.
- **Scan the label**: open the Sibionics 1 device, **Code and sensitivity**, tap **Factory sensitivity** and point the camera at the GS1 code on the package (QR or Data Matrix). The code must carry a Sibionics GTIN (`0697283164…`) with a valid check digit and the dates, batch and serial fields; a Sibionics 2 serial (`P…`/`XPT…`) is refused. The short code is taken from JugglucoNG's 16-character identity window, and changing it replays history with the new sensitivity. **Remove scanned label code** returns to the name or fallback.
- Manual reset sends the line's direct command (`24 E7 6F 34` for V120, `AA 55 10 F1` for Chinese). Automatic reset is Sibionics 2 only, as in JugglucoNG. The first request after a reset asks for index 1; if the existing session answers, the reset did not take and the saved cursor is used again.
- Sibionics 2 reset reminder (JugglucoNG): a notification 4 hours before the reset point (day 22), repeated every 2 hours until the sensor is reset, with **Reset sensor** and **Postpone 2 hours**. Postponing holds only the automatic reset at steady glucose; the forced reset 4 hours before day 23 still happens. The reminder also shows with automatic reset off, so the sensor can be reset by hand in time.

- Sensor life follows JugglucoNG: the label says 14 days, but every Sibionics 1 session is extended automatically to 572 h − 19 min (≈ 23 days 19 h 41 min). Expiry warnings and the sensor age use the extended end; the device screen shows both.
- There is no warm-up wait for any Sibionics sensor: readings are shown from the first minute, as in JugglucoNG. Earlier builds hid the first 45 minutes of a new sensor.
- The active sensor is named **Sibionics 1** in the home screen, Sensor Management, reports and the Activity Log (both variants share one internal transmitter type).

## Manual sensitivity

Sibionics 1 and 2 → **Manual sensitivity**: a factory sensitivity from 0.8 to 2.5 typed by hand
overrides the probe code, the scanned label and the sensor name, as JugglucoNG's override does.
History is recalculated with it. Leave the field empty to return to the codes.

## Scanning a Sibionics 2 label (optional)

Instead of typing the probe code, open the Sibionics 2 device and tap **Scan sensor label**. As in JugglucoNG, the GS1 label (QR or Data Matrix) must carry a Sibionics GTIN and a V120 serial:

- an `XPT…` serial that decodes as a 14-character probe code is saved as the **Sensor QR code**;
- a `P…` serial yields the short code of its structured identity (`"1"` + first 15 characters, last 11, first 8), used when no probe code is set.

Sensitivity order for Sibionics 2: probe code, label short code, Bluetooth name, then the `0316015A` fallback (1.44). A Sibionics 1 label is refused, and a label without a decodable code leaves the current setting unchanged.

## Sensor information

The device screen lists what the sensor reports over Bluetooth: the battery level (Battery service,
read at each connection and every six hours) with when it was read, and the Device Information
model number, firmware, hardware and software revisions and manufacturer when the sensor publishes
them. It also shows the wire protocol (V120 or the Chinese AA55) and the registration key group that
produced readings. Sibionics 1 may report none of these.

The battery level is read at connection. The Device Information strings are display-only, so they
are read one at a time after glucose is streaming, once per sensor; a string the sensor did not
answer before the session ended is not asked for again. (Read at connection, ahead of
authentication, an unanswered read blocks the link until iOS drops it after 30 seconds.)

A Chinese Sibionics 1 that is connected but returns neither an echo nor a data page for six
requests (three minutes) is reconnected.

## Connection log

The device screen keeps a **Connection log** per sensor: connections, disconnects with the
Bluetooth error, authentication attempts and key groups, stalled handshakes, missing readings,
resets and reconnects, up to 200 events. The newest twelve are listed; **Copy log** puts the whole
log on the clipboard for a problem report. It is cleared when the sensor is deleted.

## Recalculating history

xDrip keeps each Sibionics sensor's raw minutes (JugglucoNG's source journal). A new label code,
sensitivity, glucose model or the GS3 switch recalculates the history from that journal on the phone,
without downloading the sensor's whole life over Bluetooth; only minutes missing from the journal
are asked from the sensor. Backups include the journals, and restoring one adds only minutes the
phone does not already hold.

## Sibionics GS3

The international GS3 (the US one included) is added as **Sibionics GS3** in the device list. That is
a **Sibionics 1** with **GS3 sensor** switched on in its device settings, and the switch can also be
changed there. It then always uses the V120 protocol (no Chinese probe), the V115G algorithm, the
Hematonix fallback code `YEZ1450H` when no label code is known, and the 14 days + 36 hours JugglucoNG
allows a GS3. Switching it recalculates the sensor's history.

The GS3 sold in mainland China is a different sensor with its own protocol: add it as
**Sibionics GS3 China**, see [Sibionics GS3 China](sibionics-gs3-china.md).

The GS1 Pro sold in mainland China also has its own protocol: add it as **Sibionics GS1 Pro**, see
[Sibionics GS1 Pro](sibionics-gs1-pro.md).

## Glucose model

Sibionics 1 and 2 → **Algorithm** → **Glucose model**:

- **Stock (default)** — the manufacturer's algorithm (V116A, or V115G for the Chinese Sibionics 1).
- **Adaptive V1 (experimental)** — JugglucoNG's state model. It follows the sensor's compensated
  chemical signal (before the manufacturer's filters) with a steady and a dynamic Kalman model, and
  may leave the stock value only as far as the evidence (fall persistence, plausible rate, agreement
  with the stock direction, signal quality) allows, fading back otherwise. It shows the stock value for
  the first 120 minutes of a sensor and never sits more than a little above a low stock value.
- **Balanced (experimental)** — JugglucoNG's Balanced tracker around the stock value. It smooths
  the stock value's small 0.1 mmol/L steps (never more than 0.2 mmol/L away from it) and follows the
  stock value exactly for the first minutes, on a step of 1 mmol/L or more, on a turn, at or below
  3.9 mmol/L and when temperature or impedance jump.
- **Responsive (experimental)** — JugglucoNG's Responsive estimator: glucose and its speed, with a
  robust clamp on outliers and a small lead in the direction of the trend, kept within about 0.65
  mmol/L (16 %) of the stock value, more when the signal looks poor.
- **Adaptive V2 (experimental)** — JugglucoNG's probabilistic estimator. It reads the sensor's
  calibrated signal before the manufacturer's display filtering and deconvolution, so it follows
  changes sooner and looks less smooth. It gives a value every minute once the stock algorithm has
  produced its first correction; a minute it cannot estimate shows the stock value.

Changing the model recalculates the sensor's history, like a new sensitivity. Calibration is applied
on top of either model. Adaptive V2 is new and has had little use outside JugglucoNG: compare it
with a meter for a few days before relying on it, and switch back to Stock if it disagrees.

## Sibionics 1 (Chinese): frequent reconnects and long gaps

The Chinese Sibionics 1 tells whether it accepts the Bluetooth address that xDrip4iOS sends with each
data request: its echo is `AA 55 07 01 01` when it does and `AA 55 07 00 00` when it does not. xDrip4iOS
now uses that answer: an accepted address is kept, a refused one is replaced in the same connection.

Before this, every connection that ended without readings — very often a link lost a second or two after
connecting, logged as "The connection has timed out unexpectedly" — made the next connection try another
address. A working address was then left for six wrong ones, and with a refused address the sensor sends
nothing more, so an app in the background was not woken to try again: gaps of 20 minutes to over an hour
followed. In a trace, `keeping the authentication address` now marks a lost link that no longer changes
the address, and `refused the authentication address; asking again with the next one` a real refusal.

Frequent "connection has timed out" disconnects themselves are radio: distance, the body between phone
and sensor, or a phone case. Keeping the phone on the same side as the sensor helps. Readings missed while
disconnected are filled in from the sensor's history on the next connection.

## Last link problem and "no signal"

The device screen's sensor information starts with **Last link problem**: why readings stopped (link
lost, no readings while connected, sensor not responding, sensor refused every address, authentication
failed) and when. It stays until the next reading arrives. On Home, the reading age turns amber and adds
**no signal** once a one-minute sensor (Sibionics, Libre 2, Libre 3) has not been heard for 3 minutes,
or any other sensor for 11 minutes.

## Bluetooth is off

If the phone's Bluetooth is switched off (Settings, Control Center, a Focus or an automation), no sensor can be
heard and no reading arrives, and iOS gives the app no other sign than the Bluetooth state `poweredOff` in the
trace (`centralManagerDidUpdateState ... new state is poweredOff`, no `poweredOn` after it). While it is off and a
Bluetooth CGM is the master source, Home shows **Bluetooth is off** in place of the reading age (also when no
reading is recent enough to show, where it used to show only `---`), the sensor row at the bottom says the same,
and a notification is sent at once (also with the app in the background, because the app is woken for the state
change). The notification goes away when Bluetooth is back on and the sensor reconnects by itself; the missed
minutes are filled in from the sensor's history. If Bluetooth is on in Settings but the app still reports
`poweredOff`, restart the phone.
