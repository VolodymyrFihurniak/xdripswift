# Bluetooth insulin pens (InPen and Pendiq 2.0)

Settings → Experimental features → Treatments and devices → **Insulin pens** → **Bluetooth pens**. Ported from
xDrip+ (`insulin/inpen` and `insulin/pendiq`, by JamOrHam, GPL-3.0, see `THIRD_PARTY_NOTICES.md`). The doses a pen
reports join the same review and import as the NFC pens (`InsulinPenImport`), so the insulin choice, the
"already logged" check and the merge with hand-written entries work the same way.

> **Never tried on a real pen, a phone or the CI.** The code was written against xDrip+'s source and checked with
> an independent Python port (`tools/ble_pen_reference.py`) and scripted pens in `BluetoothPenTests`. The two
> weakest points are named under "Unverified".

## Using it

1. **Find an InPen** or **Find a Pendiq**, then tap the pen in the list. An InPen is awake for only a few seconds after
   a dose, so deliver a dose (or the priming dose, see below) and search at once. A Pendiq is found while it is on.
2. Choose the pen's insulin under **Pens** (a pen with a basal or premixed insulin logs basal injections).
3. **Read now** connects to a paired pen. With **Keep connecting in the background** on, a connection to every paired
   pen stays pending and iOS completes it whenever the pen wakes, also with the app in the background. This does not
   survive the system ending the app: there is no state restoration.
4. **Add doses automatically** (on by default, as xDrip+ always did) adds every read's doses the way the review would
   with its default ticks: air shots and doses already logged stay out, a dose that confirms a hand-written entry moves
   that entry to the pen's time. Off: the doses wait on the pen's row (**Review n doses**).

### InPen

* The first connection pairs the phone with the pen. The pen only accepts it when the person dials the priming dose
  (2 units unless changed under **Priming dose**) and delivers it into the air with the top pressed. iOS then shows
  its own pairing sheet; there is no bonding call on iOS.
* **Detect air shots**: a dose of the priming size followed by another dose within the window (2 minutes) is an air
  shot; a lone one counts as an air shot unless **Count a lone priming dose as an air shot** is off. A lone dose that
  has just happened is held back until the window has passed.
* Records are read by index, at most 80 per read, after a keep-alive when there are more than 30. If the link drops
  half way, what arrived is kept and the next read continues after the last unbroken record. A pen whose counter went
  back (a reset) starts again from its first record (a fork addition: xDrip+ would stop for ever).
* A rewind record (a cartridge change) is counted, not logged.

### Pendiq 2.0

* The pen's PIN is set under **Pendiq PIN** (0000 unless changed on the pen). A different PIN stops the read.
* The pen's clock is set to the phone's local standard time on every read (xDrip+ sends the zone's offset without
  daylight saving), and dose times are read back the same way.
* The log is read newest first, one record per request, until a record the app already has, a record older than two
  days or the end of the log. Doses have a resolution of 0.01 U (stored as tenths of a unit like all pen doses).
* **Dial n units** on a Pendiq row sets a dose on the pen on the next connection (xDrip+ "dose prep").

## How it is built

`xDrip/Managers/Therapy/InsulinPenReader.swift`, from `// MARK: - Bluetooth pens` on. Everything but the radio is a
value type that takes what the pen said and answers with what to do next: `InPenProtocol`, `InPenRecord`,
`InPenPlan`, `InPenSession`, `InPenPrimeDetection`; `PendiqProtocol`, `PendiqPacketStream`, `PendiqPacket`,
`PendiqSession`. `BluetoothPenLink` is the only CoreBluetooth code (own central, like `GlucoseMeterLink`).
`BluetoothPenInbox` stores a read in the pen's record (`InsulinPen.pending`, `readCursor`, `cursor`: the read cursor
is how far the pen was read, the cursor how far the person reviewed) and imports it. A pen is stored in
UserDefaults `experimentalInsulinPens` with serial `<kind>:<peripheral identifier>`; `bluetoothPenAutoAdd`,
`bluetoothPenBackground`, `inpenDetectPriming`, `inpenPrimeUnits`, `inpenPrimeMinutes`, `inpenOrphanPrimesIgnored`,
`pendiqPin`, `pendiqSequenceCounter`, `pendiqDoseUnits` are the settings.

## Unverified

* **InPen pairing key.** xDrip+ builds the bonding packet from bytes 11 to 13 of the raw scan record. CoreBluetooth
  gives a dictionary, so `InPenAdvertisement.reconstructedRecord` rebuilds a record in the order the standard puts the
  fields. Where those bytes land is a guess until a real pen's advertisement has been compared; the rebuilt record is
  written to the trace (category `InsulinPens`). A pen that is already paired (for example by the manufacturer's
  app) answers "authenticated" and needs no packet.
* **Pendiq timing.** xDrip+ writes the first request twice, two seconds apart, because a sleeping pen overlooks the
  first; the port copies that. xDrip+ ignores the CRC of a reply; the port drops a packet whose CRC fails.
* How iOS behaves with the pairing sheet, with a pending connection in the background, and with notification
  fragmentation on a real Pendiq.

Not ported: Pendiq live-report restart, preparing a Pendiq dose from the treatment editor, state restoration, an
InPen rewind note entry.
