# GlucoMen NFC meters

xDrip4iOS can read the results stored in a GlucoMen **Aero 2K** blood glucose meter over NFC and log them
as BG checks (glucose) and notes (ketones). It is a port of the GlucoMen reader in xDrip+ (written by
JamOrHam for NightscoutFoundation/xDrip, GPL-3.0). **Written without a device: never tried on a real
meter or an iPhone.**

## Where

Settings → Experimental features → Treatments and devices → Glucose → **GlucoMen (NFC)** → Meter and
scanning.

1. Tap **Scan a GlucoMen meter**.
2. Hold the top of the iPhone against the meter until the sheet says the meter was read (a few seconds;
   the first scan of a full meter can take a little longer).
3. The message under the button says what was added.

There is no background reading on iOS (NFC needs the person's tap), so a scan is always started by hand.
Android's xDrip+ reacts to the tag by itself; here the button is the only difference.

## What is read

- The meter is an ISO 15693 tag (ST25DV chip, manufacturer 0x02, product code 0x26) with a fixed memory
  map; the app recognises it by the tag identifier. Anything else is refused ("not a supported GlucoMen").
- Order, as in xDrip+: serial number (blocks 6-7), index (block 8: number of glucose records, number of
  ketone records, memory state), glucose records newest first (from block 209, two blocks each), then
  ketone records newest first (from block 9, two blocks each). Each record is one request.
- A record is used only when its check digit matches, its date is valid, it is not a control-solution
  test, it is from 2022 or later, and, for glucose, it is above 1.0 mmol/L.
- **Reading stops at the first result that is already logged** (a BG check within a minute and 1 mg/dL, or
  a note with the same text within a minute), at the first result older than 30 days, and at the end of
  the records. If the meter reports its memory as full, neither of the first two stops it (a full memory
  wraps around, so order says nothing) and every record is read.
- Glucose results become BG check treatments (`enteredBy` "GlucoMen <serial>"), the same path as the
  Bluetooth meters, and go to Nightscout with the other treatments. Ketone results become Note treatments
  with the text "Ketone 2.4 mmol/L". The switch "Also read ketone results" (on by default, as in xDrip+)
  turns them off.
- The meter has no time zone: its clock is read as this phone's local time.

## What is different from xDrip+

| xDrip+ | here |
|---|---|
| Android reacts to the tag; a setting switches the feature on | a button starts an NFC session |
| records are handed to a background thread while they are read | the stop rule runs on a snapshot of the treatments taken before the scan; nothing is written until the scan has ended |
| a glucose result in the future makes `BloodTest.create` refuse it, which the loop takes for "already known" and stops | up to ten minutes ahead it is moved to now (as `BloodTest.create` does), further ahead it is skipped and reading goes on |
| ketone values written in the display unit (a mg/dL phone would write 21 for 1.2 mmol/L) | always "mmol/L" |
| mg/dL factor 18.01559 | 18.0182, the factor of the fork's Bluetooth meters (less than 0.02 % apart) |
| no bound on the number of ketone records | at most 100: the records of that area would run into the glucose area |
| a failed read ends the scan | a read is tried three times; after that what was read is kept and the message says the read was cut short; reading stops after 50 seconds so the 60-second NFC session does not end first |

Results the meter shows in mg/dL (a flag in the record) are not read: xDrip+ does not read them either
(its value byte is in tenths of mmol/L and the format for mg/dL is not known). They are counted and the
message says so.

## How the request is sent

xDrip+ sends the raw bytes `02 33 <block lo> <block hi> <count-1 lo> <count-1 hi>`: flags 0x02 (high data
rate, no UID), command 0x33 (ISO 15693 / NFC Forum Type 5 *extended read multiple blocks*). On iOS the same
command is `NFCISO15693Tag.extendedReadMultipleBlocks(requestFlags: .highDataRate, ...)`. If that call
fails before anything has been read, the request is sent once more as the raw bytes with
`sendRequest(requestFlags:commandCode:data:)` (iOS 14), and whichever of the two works is used for the
rest of the scan. Which of them the iPhone really needs, how CoreNFC sets the request flags of an extended
command, and whether it keeps the connection through a long run of single reads (an ST forum thread
mentions `restartPolling` after a lost tag with a similar chip) could not be checked.

## Tests

`xDrip Tests/GlucoMenTests.swift`. The record, index, serial and read-request vectors come from the
unchanged xDrip+ Java classes run on the JVM (`tools/glucomen_reference/run.py <xDrip clone>`; only the
lombok annotations are removed). The walk and the reader are the fork's logic and are tested against a
simulated meter; nothing was compared with a real GlucoMen.

## Not ported

- other GlucoMen models (xDrip+ knows only the Aero 2K; an unknown tag is refused);
- the sounds xDrip+ plays on connect and on new data;
- the mg/dL record format (not known).
