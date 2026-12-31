# Anytime / Yuwell CGM

xDrip4iOS can read an Anytime (Yuwell) CGM transmitter of the CT2, CT4 or CT5 family directly over
Bluetooth, without the manufacturer's app.

**Nothing in this driver has been compiled, tested or tried on a real sensor.** It is a port of
JugglucoNG's `drivers/anytime` package (GPL-3.0, commit `7a224e159d38726ba527b7db3cef6725fbea367a`)
written without a Swift compiler and without hardware. The unit tests use vectors computed by
running the unchanged Kotlin code on the JVM; they prove the arithmetic and the decision tables, not
the behaviour of a transmitter or of iOS. Expect to find problems; the troubleshooting log (source
"Anytime") is the first place to look.

## Where

Devices → **+** → CGM → **Anytime**. A notice explains the preparation, then **Scan** lists
every advertisement whose name belongs to a supported family and connects to the one you tap. Scanning runs in the foreground
only; once a transmitter is known the app reconnects to its address. The device screen shows the
family, Bluetooth name, transmitter version, whether it is bound to this phone, the sensor code (when
one is known), session start, expected end, latest record number, battery, last reading, working and
baseline currents, temperature, counter electrode voltage, and the last link problem. The skin
temperature of the readings also shows as a card in **Statistics → Summary**, for information only.

## Families

The family comes from the advertised name (JugglucoNG `AnytimeRegistry`):

| Family | Name | Service | Values |
| --- | --- | --- | --- |
| CT2 | `SN04…` and the other CT2 prefixes | 16-bit `FFF0` (notify `FFF2`, write `FFF1`) | JugglucoNG's empirical CT-14 model |
| CT4 | `SN72…` to `SN90…` | 128-bit `00001000-1212-efde-1523-785feabcd123` (notify `…1001…`, write `…1002…`) | MK4 chain (`AnytimeCalibrator`) |
| CT5 | `Anytime…` | same 128-bit service, frames encrypted | computed by the transmitter itself |

**Refused:** CT2.5, every CT3 family (CT3, CT3-Plus, CT3-Yuwell, CT3-Ultrasonic) and names the table
does not know. The driver connects, recognises the name, shows "Unsupported family" as the last link
problem and disconnects. Their glucose comes from `AnytimeNativeAlgorithm`, JugglucoNG's 1,000-line
port of a decompiled vendor kernel, which this fork does not carry (see below).

Reading interval is 3 minutes for every family. Warm-up is held back by the driver itself (CT2 60
or 180 minutes depending on the prefix, CT5 40, CT4 60, counted from the sensor's own start); xDrip's
own warm-up is 0 so it does not hide readings twice.

## Sensor code (CT4)

A CT4 computes nothing itself and does not report its code, so the factory slope has to come from the
box. Enter it under **Sensor code (CT4)**: on the add screen before you pick the transmitter, or on its
device screen. **Scan code** reads the QR or Data Matrix on the box, **Type code** takes it as text.
Accepted codes are the ones JugglucoNG's setup wizard accepts; a product (UDI) label is refused because
it carries no calibration.

- The code sets `K0` of the MK4 model (without it `1.13`). It applies to readings computed from then
  on; readings already stored are not computed again.
- A code with voltage mode 1 makes the first binding skip the voltage switch, and V13xx / V14xx
  firmware is told the code's voltage mode only when there is a code. Both happen only while the
  transmitter is being bound.
- The code is not written into the transmitter (JugglucoNG's app never does either).
- A code entered before the last reading of the previous sensor is dropped when the record counter goes
  back, so a new sensor on the same transmitter does not get the old one's slope. Enter its code then.
- CT5 reports its own code and CT2 does not use one.

## Before you scan

1. Close the manufacturer's app. A transmitter talks to one phone at a time.
2. With several Anytime transmitters in range, pick yours by its name.
3. If iOS asks to pair, accept.

## What it does

- **CT5.** `getDate` → `check` → `setID` (`0x30`, with random bytes; the answer carries the session
  cipher key) → `querySSN` (`0x3F`, answers with the sensor code the driver decodes into K and R) →
  `setParameters` (`0x38`) → `init` → streaming. A transmitter that is already bound goes
  `checkID` (`0x31`) → date → streaming. A cached cipher alone goes straight to streaming. Every live
  push (`0x35`) is acknowledged at once. The cipher key and the identity bytes are in the Keychain
  and are never written to a trace.
- **CT2.** `0x48` handshake → ack → `setDate` (`0x54`) → ack → `init` (`0x53`) → ack → streaming.
- **CT4.** `transmitterFormal` (`0x20`; `reset` `0x11` instead when the stored state says it is bound, which
  asks the transmitter to confirm the session; `check` straight away for a sensor code with voltage mode 1) →
  optional `modifyVoltage` → `check` → `setDate` and `init`, both best effort → a 650 ms grace → streaming.
- One write slot with a priority queue (a live acknowledgement goes before a history pull), a
  response must match the request that is waiting for it, a command with no answer in 8 s is a
  protocol timeout and recycles the link, and a handshake that stalls for the reading interval plus
  60 s does the same.
- History: pulls the ids a gap left (`0x55` on CT2; `0x08` for one record or `0x22` for a series on
  CT4; `0x37` on CT5), de-duplicated by id. CT5 keeps a persisted gap record (pending range, failure
  snapshot, resolved and skipped ids, about 1,500 newest) and repairs a gap over several connections; CT2
  and CT4 repair forward after init and after a reset, and again whenever the live id jumps (60 records on
  CT2, 480 on CT4). A fresh sensor takes only its 24 most recent records.
- A CT2 (CT-14) answers a pull it cannot serve with id `0xFFFF`, which does not say which id was asked
  for. While a gap behind a live push is repaired, only the asked id is skipped and the pass goes on.
  After a pull has timed out on a link such an answer cannot be attributed, so the repair stops and
  starts again on the next connection. An outstanding CT2 or CT4 gap is kept across reconnects (in
  memory, not across an app restart), and a late answer for an earlier id is stored without moving the
  pass (JugglucoNG `a6aa5976c`, `90b96002b`, `06b4d0b8c`).
- The transmitter sends a record number, never a time, so the timeline starts at the arrival of the first
  live record minus its number times 3 minutes. xDrip starts a sensor from that date once, and again after
  the record counter goes back by more than 48 (treated as a new session, the session state is cleared).
- Watchdogs: no sensor data for 4 reading intervals recycles the link, 3 intervals without a live
  push asks for the latest record, and CT4 checks its telemetry hourly.
- Reconnects wait at most 8 seconds (iOS may suspend the app soon after a disconnect); a failed
  connect counts as a timeout for the back-off, which doubles up to one reading interval.

## What differs from JugglucoNG because of iOS

- No bond-state API, no MTU request, no connect timeout. "Bound" is what the transmitter's own
  answers say; CT5 secrets "held here" means they are in the Keychain.
- The primary service's notification is enabled by the base class; the CT2 `FFF2` notification is
  enabled by the driver, and a 6 s fallback starts the handshake if the confirmation never arrives.
- The identity frames of CT5 (`0x30`, `0x31`, `0x38`, `0x3F`) bypass the base class, which traces
  every received value, and their writes are logged without a payload.
- Per-address state is `AnytimeDeviceState`, a JSON value in UserDefaults (`AnytimeDeviceStore`),
  and the CT5 secrets are one Keychain item per address (`AnytimeCt5SecretStore`, device only, after
  first unlock, never synchronised). Both are removed when the peripheral is deleted.
- Readings go straight to xDrip; JugglucoNG's Room import buffer does not exist here.

## CT5 after the rated life (estimate from current)

A CT5 stops computing glucose when its rated life ends (record 7695, about 16 days) but keeps
reporting the working-electrode current. JugglucoNG learns a current-to-glucose scale from the
transmitter's own output and turns later current into an estimate. In this fork that is a toggle on
the device screen, **Estimate from current after rated life**, **off by default**: the estimates are
stored and shown as ordinary readings (Home, alarms, uploads), only the device screen marks the last
one as estimated.

- JugglucoNG measured 1.5 to 4 % mean absolute relative difference out of sample against the
  transmitter's own value one to two days earlier, from a single sensor's life. That is not a
  clinical accuracy figure.
- The scale is not constant: it climbs early in life, peaks around day 4 and then decays about
  0.9 % per day, so a stale scale drifts low.
- With nothing learned (a sensor first seen after the transmitter stopped), the family default of
  13.3 mg/dL per nA is used. The device screen shows the learned scale and its sample count.
- Only used for ids that are not advancing, never during warm-up, and clamped to 20 to 600 mg/dL.

Do not dose insulin on these values without checking.

## Calibrate in the transmitter and restart (CT5)

A CT5 computes glucose itself, so it is the only Anytime family that can take a fingerstick or be restarted
from the app. Both actions are in the second part of its device screen, ported from Glucy (JugglucoNG).
**Neither has been tried on a real sensor.**

**Calibrate in the transmitter** (off by default, turning it on asks first):

- A fingerstick entered with the calibration button is written into the transmitter (`0x09`), and any `0x09`
  answer counts as the acceptance. xDrip applies no calibration of its own to that sensor while the switch is
  on, and a Bluetooth meter reading is never written, only a value the person enters.
- It is written only while the transmitter is streaming, at least 24 hours after the session started, with a
  trace that over the last 20 minutes is neither moving (0.06 mmol/L per minute or more) nor noisy (0.2 mmol/L
  or more), and only between 20 and 600 mg/dL. Otherwise Sensor Management says why it was not sent. The value
  stays in xDrip's calibration history either way.
- Once the transmitter may hold a value (accepted, or written and not answered), the switch stays on until a
  new session: a restart, or the record counter going back.

**Restart sensor** ends the transmitter's session so that a new one can be bound: identity check, the three
unbind frames in turn, the bind flag when there is no answer, and one new registration of the temporary id
before giving up. When the transmitter confirms, the session and its key are erased here, the link is dropped
and the new bind starts about 15 seconds later. Readings already in xDrip stay. While it runs, the start-up
handshake does not go on underneath it, so it cannot start a measurement.

## What is not done

Deliberate differences from JugglucoNG. Each one is a gap to close with a real sensor in hand.

- **CT2.5 and the CT3 families** (the native kernel `AnytimeNativeAlgorithm`). It is a decompiled
  port with a documented deviation the author could not reproduce (a `rand()`/`time()` driven
  perturbation) and was never compared with a real CT3 capture. The fork refuses these names
  rather than show a guess; JugglucoNG's linear K/R fallback is ported but never presented as glucose.
- **Fingerstick calibration inside the transmitter for CT2 and CT4.** Their glucose is computed on the phone, so a
  fingerstick entered in xDrip is applied by xDrip's own weighted calibration on top of the driver's value (CT4's
  model ignores a reference written to the transmitter).
- Reset and unbind commands for CT2 and CT4: JugglucoNG offers a restart for CT5 only.
- CT5 credential export and import (`AnytimeCt5CredentialFile`), so a new phone cannot take over a
  bound CT5 without unbinding it first.
- `tryCt4HandshakeFallback`, the service-discovery recovery and the older-history background pass.
- The persisted interrupted-backfill record of CT2 and CT4 (CT5 has its own, ported).
- The periodic telemetry check for CT2 (its pushes carry the battery) and CT5.
- History older than what the gap logic asks for; there is no "download the whole session".

## Where the code is

| What | Where |
| --- | --- |
| Frames, CT5 cipher, sensor code parser, family table, profiles | `xDrip/BluetoothTransmitter/CGM/Anytime/AnytimeProtocol.swift` |
| Retry, history, clock, raw scale, calibration and trend policies, the restart steps | `xDrip/BluetoothTransmitter/CGM/Anytime/AnytimeSession.swift` |
| CT2 / CT4 / CT5 glucose paths, MK4 calibrator | `xDrip/BluetoothTransmitter/CGM/Anytime/AnytimeAlgorithm.swift` |
| Connection, state store, CT5 secret store, settings, link problems | `xDrip/BluetoothTransmitter/CGM/Anytime/CGMAnytimeTransmitter.swift` |
| Peripheral and Core Data entity | `xDrip/BluetoothPeripheral/CGM/Anytime/`, `xDrip/Core Data/classes/Anytime+*.swift`, model `xdrip v41 Anytime` |
| Device screen, scan notice, code entry | `BluetoothPeripheralDetailState.swift` (`makeAnytimeSections`, `makeAnytimeCodeRows`, `scanPreparationNotice`), camera in `SensorCodeScannerView.swift` |
| Strings | `Texts_BluetoothPeripheralView` (`anytime.*`), `xDrip/Storyboards/{en,uk}.lproj/BluetoothPeripheralView.strings` |
| Tests | `xDrip Tests/Anytime{Protocol,Session,Algorithm,Driver}Tests.swift`, code vectors from `tools/anytime_code_reference/run.py` |

The Core Data entity (`Anytime`, model `xdrip v41 Anytime` = v40 AiDex + this entity) only links to
its `BLEPeripheral`. The type is `BluetoothPeripheralType.anytimeType` (raw value `Anytime`) and
`CGMTransmitterType.anytime` (`FactoryValueXDripCalibrator`: the values are the transmitter's or the driver's own, a fingerstick entered in xDrip moves them by an offset;
`NoCalibrator` while a CT5 calibrates in the transmitter).

## Notes for the next driver

On top of the checklists at the end of `docs/ican.md` and `docs/aidex.md`:

- Float arithmetic has to stay in `Float` exactly as in Kotlin, and tests compare
  `Float.floatToIntBits` with `Int32(bitPattern:)`. Kotlin `toInt()` and `roundToInt()` differ from
  Swift's conversions on NaN and at the limits; the helpers `anytimeKotlinInt` and `anytimeKotlinRound`
  carry the Kotlin rules.
- A Kotlin `Handler` maps badly onto a central queue. Delayed work goes through one helper with a
  per-name token plus a connection generation, so a timer of an older connection does nothing.
- `super.` inside an escaping closure does not compile; route it through a private method.
- A commit that adds enum cases without the `BluetoothPeripheralManager` switches does not compile;
  keep the enum commit, the manager wiring and the transmitter in one push.
- Anything that turns a sensor's raw signal into a value past its rated life should be opt-in.
