# CareSens Air CGM

xDrip4iOS can follow an i-SENS CareSens Air transmitter directly over Bluetooth, without the
manufacturer's app and without the manufacturer's online service. The glucose value is calculated in
this app from the sensor's raw signal by JugglucoNG's open calibration engine.

**Nothing in this driver has been compiled, tested or tried on a real sensor or on a phone.** It is a
port of JugglucoNG's CareSens Air driver (GPL-3.0, commit `8b18dc76c93afbd9bb66e80ff51eac01394a4276`)
written without a Swift compiler and without hardware. The unit tests use vectors computed by running
the unchanged Kotlin on the JVM (and an independent Python port for the factory block); they prove the
arithmetic and the decision tables, not the behaviour of a transmitter or of iOS. Expect to find
problems; the troubleshooting log (source "CareSens Air") is the first place to look.

**The glucose values have not been compared with the manufacturer's app.** Do not dose insulin on them
without checking.

## Where

Devices → **+** → More brands → **CareSensAir**. A notice explains the preparation, then **Scan** lists every
advertisement whose name starts with `CSAir ` (followed by the last four characters of the transmitter's
serial) and connects to the one you tap. Scanning runs in the foreground only; once a transmitter is known
the app reconnects to its address. The device screen shows the Bluetooth name, serial, firmware, sensor id,
lot and expiry, the session start, the registration state, the raw battery value, the last reading, any
records that could not be recovered and the last link problem.

## Before you scan

1. Close the manufacturer's app. A transmitter talks to one phone at a time.
2. Have the 6-character PIN printed on the sensor box at hand. The first time the driver uses a protected
   characteristic, iOS shows its own pairing dialog: type the PIN there and tap Pair. (The Android app sets the
   PIN from the box's QR code; iOS has no API for that, so nothing is scanned or stored here.)
3. With several transmitters in range, pick yours by its name and signal strength.

## How it works

The transmitter does not stream. It advertises for a short time around every five-minute record. Each link
runs the same handshake and is then dropped again:

1. read the serial and the firmware version;
2. firmware 1.5 and later: register this phone (a transmitter that belongs to another app refuses, and the
   device screen says so);
3. subscribe to the data and control characteristics, authenticate with the AES-256-CBC key that is derived
   from the serial (firmware before 1.4 gets a fixed payload);
4. ask once for the factory data (446 bytes, CRC-16 checked, the sensor's calibration parameters);
5. ask for every record after the last one received (84 bytes each: 30 ADC samples, a temperature and the
   measurement clock), then let go.

A record that was missed is asked for again from the last received sequence; after two attempts it is given
up and the device screen names the missing numbers (JugglucoNG behaviour). The base class reconnects with a
pending connection that completes at the next advertisement, so the app is woken by the sensor itself.
After a failed link the app waits before it asks again. Once a sensor has delivered readings the wait is at
most 8 s: a longer one is cut off when iOS suspends the app, with nothing pending to wake it.

## Glucose

The calibration engine (`Sibionics2Core/.../drivers/caresens/calibration`, vendored Kotlin behind
`CareSensAirFacade`) is a pure function of the factory block and the sequence of raw records. The app therefore
keeps an append-only journal of every record it received (Application Support/`caresens-air/<hash of serial>`,
`config.v1` + `records.v1`, CRC-32 per entry; a torn last entry is ignored, damage inside the file is reported)
and **replays it** into a fresh engine after a restart instead of persisting the engine's state. A reading is
delivered only when the engine's result is usable: an exact result, no error bit, a glucose strictly between
35 and 505 mg/dL, a final sequence from 1 to 4608 and a measurement time after the legacy clock sentinel.

xDrip's calibration button works as for the other direct sensors (`FactoryValueXDripCalibrator`: a fingerstick
becomes an offset, nothing is written to the sensor).

## What is not done

- Scanning the QR code on the sensor box (the serial comes from the transmitter, the PIN is typed into iOS's
  dialog).
- JugglucoNG's takeover of a sensor that Juggluco's native code already runs, the MTU request, the alarm-clock
  wake-ups and the rewrite of smoothed history.
- Removing a stale bond (an app cannot do that on iOS): if iOS keeps a pairing the transmitter dropped, forget
  the device in Settings → Bluetooth and add it again.
- A journal is kept when the sensor is deleted from the app (a sensor that is added again keeps its history);
  stale journals are not cleaned up.

## Open risks

- The Kotlin/Native build of the calibration engine and its floating-point results (the tests allow a
  difference of 1e-9 against the JVM) are first checked by the CI.
- The pairing dialog and the timing of the handshake inside the sensor's short advertising window.
- The hand-written `project.pbxproj` entries and the Core Data model `xdrip v45 CareSensAir` (v44 plus the entity;
  when other branches also add a model version the numbers must be reconciled).

## Tests

`CareSensAirProtocolTests` (frames, CRCs, the authentication key, record parsing, the factory-data assembler),
`CareSensAirSessionTests` (journal, gaps, duplicates, recovery), `CareSensAirEngineBridgeTests` (the native
engine against golden lines made by the JVM: ten sequences out of 400 records), `CareSensAirDriverTests`
(registration, retry arithmetic, device state, texts) and the Kotlin `jvmTest` suite (`CareSensAirFacadeTest`,
the calibration tests, `CareSensAirFactoryBlockTest`). `tools/caresens_factory_reference.py` is the Python port
that produced the factory-block vectors from JugglucoNG's `Common/src/main/cpp/air/air.hpp`:
`python3 tools/caresens_factory_reference.py <path to air.hpp>`.
