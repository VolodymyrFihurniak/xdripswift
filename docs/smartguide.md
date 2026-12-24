# Accu-Chek SmartGuide CGM

xDrip4iOS can follow an Accu-Chek SmartGuide sensor directly over Bluetooth, without the manufacturer's
app and without the manufacturer's online service. The sensor speaks the standard Bluetooth
Continuous Glucose Monitoring profile and reports a finished glucose value itself, so there is no
calibration engine and no algorithm in this driver: the value on the screen is the value the sensor sent.

**Nothing in this driver has been compiled, tested or tried on a real sensor or on a phone.** It is a
port of the xDrip+ driver (`libglupro` / `GluProBle`, `cgm/glupro` / `GluProService`, `GluProBackFill`,
`GluPro`; GPL-3.0, xDrip+ commit `b20dbda63cd078fcca83c9d9d20853edecdb2409`, parsers cross-read against
Nordic's Android BLE library 2.6.1 CGMS classes) written without a Swift compiler and without hardware.
The unit tests use vectors computed by a Python port (`tools/smartguide_reference.py`); they prove the
arithmetic and the decision tables, not the behaviour of a sensor or of iOS. Expect to find problems; the
troubleshooting log (source "Accu-Chek SmartGuide") is the first place to look.

**The glucose values have not been compared with the manufacturer's app.** Do not dose insulin on them
without checking.

## Where

Bluetooth → **+** → CGM → **Accu-Chek SmartGuide**. A notice explains the preparation, then **Scan**
lists every nearby device that advertises the standard glucose service (`181F`), with its name and signal
strength, and connects to the one you tap. (xDrip+ does the same: the sensor's name carries no fixed
prefix.) Scanning runs in the foreground only; once a sensor is known the app reconnects to its address.
After a failed link it waits before it asks again, at most 8 s once the sensor has delivered readings: a
longer wait is cut off when iOS suspends the app, with nothing pending to wake it.
The device screen shows the Bluetooth name, serial, model, manufacturer, firmware and hardware
revision, the session start (and the one the sensor holds), the session length, the reporting period, the
last reading, the trend and signal quality the sensor reports, its status flags, the last fingerstick sent,
the last history request, the number of records withheld as a sensor fault and the last link problem.

## Before you scan

1. Close the manufacturer's app. A sensor talks to one phone at a time.
2. Have the 6-digit PIN of the sensor at hand. The first time the driver uses a protected characteristic,
   iOS shows its own pairing dialog: type the PIN there and tap Pair. Nothing is scanned or stored by this
   app. (Android sets the PIN from the app; iOS has no API for that.)
3. With several devices in range, pick yours by name and signal strength.

## How it works

The sensor pushes a record every reporting period (5 minutes unless it says otherwise) and keeps the
connection open. One link runs these steps, each with its own deadline:

1. subscribe to the CGM measurement notifications (`2AA7`; this is the first protected characteristic, so the
   pairing dialog appears here; up to three attempts three seconds apart, 60 seconds for the person to type
   the PIN);
2. subscribe to the record access control point (`2A52`) and the CGM control point (`2AAC`) indications;
3. read the CGM status (`2AA9`, which says how many minutes ago the session started), the session start time
   (`2AAA`), the session run time (`2AAB`, in hours; 0 or 720 and more counts as the default 336) and, where the
   sensor did not give them yet, the Device Information strings (`180A`);
4. ask for the communication interval, then stream.

Records that arrive before the session start is known are held and stamped afterwards. The session start is
derived like in xDrip+: `now - status time offset`, kept when it is within 120 seconds of the stored one, and a
start that moves by more than an hour is a new sensor (`newSensorDetected`). A reading's time is the start plus
its offset, never later than now.

## Which readings are stored

Same rules as xDrip+: a value is a number in mg/dL; the profile's LOW (negative infinity) is stored as 38; NaN,
positive infinity, zero or negative and anything above 600 are skipped; a record whose CRC does not match is
dropped. **Fork addition:** a record that carries the *sensor malfunction* or *general device fault* flag is not
stored (xDrip+ stores it) and is counted on the device screen. The sensor's other status flags are only shown.
Readings are one per period, so the device is treated as a 5-minute sensor everywhere (Loop, watch, Home).

## Missing records

A link that was down leaves a hole. The driver keeps a ledger of the record offsets it received (the last 9
hours) and, when a reading arrives, looks for the newest hole of the last 8 hours (more than one period plus a
minute between two readings, two periods plus a minute at the head). It asks the record access control point for
that range with 5 minutes of margin on both sides; answers are ordinary records and are stored like live ones
(duplicates are dropped by their offset). A range is asked for at most once an hour and any request at most once
every 5 minutes, so a hole the sensor cannot fill is not asked for with every reading. What the sensor no longer
holds cannot be recovered.

## Fingersticks

A fingerstick entered in the app is queued and written to the sensor itself through the CGM control point
(xDrip+ behaviour; xDrip's own calibrator stays out, `NoCalibrator`, like MQ and G7). Only 40 to 400 mg/dL, taken at
most an hour ago and not in the future, are accepted; the entry is written only while it is less than 8 hours
old and the session start is known, and announces the next calibration 12 hours after the reference. If the
sensor's status says calibration is not allowed, the entry waits. The device screen shows the outcome (waiting,
sent, accepted, refused, not allowed, dropped). The sensor decides what to do with the value: a factory-calibrated
sensor may ignore it or change its own output, which this app cannot check.

## Session start write

xDrip+ writes the session start time to the sensor when the label it holds is more than two minutes away from the
start derived from the status. This fork does that **only when the switch "Write the session start time to the
sensor" on the device screen is on** (off by default), because it changes data in the sensor and was never tried.

## Differences from xDrip+

- Pairing is the system dialog (no PIN in the app).
- iOS keeps a pending connection by the stored identifier instead of alternating between a name scan and a plain
  connect; scanning for a new sensor runs only while the app is on screen.
- Malfunction and device-fault records are withheld; the session start write is opt-in.
- The ledger replaces xDrip+'s look at the stored readings when finding holes.
- The calibration frame uses the type/location byte `0x11` (finger, capillary) of the profile; xDrip+ writes `0x01`.

## Not ported

Everything around the driver that is Android plumbing: the UI-based and companion-app collectors, Wear OS and
watch complications, the phone-number and cloud login of the manufacturer's apps (the fork makes no call to the
vendor's servers), notification channels, broadcast intents. Alarms use the fork's own alert system.

## Open risks (first things to check on a phone)

- The pairing dialog: does the first subscribe trigger it, and does the retry after a dismissed dialog work?
- The Nordic status-bit mapping of the three annunciation octets against the profile specification.
- The calibration write: type/location byte, whether the sensor answers on `2AAC`, and what it does with the value.
- The session start write (only with the switch on).
- The SFLOAT decoding of real records (a value between two representable floats) and the end-to-end CRC.
- Backfill: that the record access control point range filter (`[01 04 01 lo hi lo hi]`, offsets in minutes) is what
  the sensor expects, and the result code handling (op 6, 1 = success, 6 = no records).
- The hand-written Xcode project entries (ids `5DA5…`).
