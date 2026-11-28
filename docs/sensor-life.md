# Maximum sensor days of the new CGM drivers

Home ("age / maximum"), Sensor Management (status, remaining time, expiry date), the experimental
"Day N / T" counter, the Loop metadata, the watch and the two sensor-expiry reminders all count against
`CGMTransmitter.maxSensorAgeInDays()`. For the iCan, AiDex, Anytime, MQ and Ottai drivers that value
follows JugglucoNG: its sensor card takes the lifetime window from the **expected end** of the sensor, then
from the **official end**, then from a fixed 14 days
(`ManagedSensorStatusPolicy.resolveLifecycleSummary`), and rounds the total to the nearest whole day.
Each driver's `getOfficialEndMs` / `getExpectedEndMs` decides which of the two it fills.

| Driver | Maximum shown | Where the number comes from | JugglucoNG |
|---|---|---|---|
| iCan | **28 days** for every family | `ICanConstants.advisoryLifetimeDays`: the status counter of late-life iCan firmware freezes at exactly 28 days (40320 minutes). The model's rated life (15, 14, 9, 8 or 7 days, `ICanProfile.ratedLifetimeDays`) is the *official* end and has its own "Rated end" row on the device screen | `ADVISORY_EXPECTED_LIFETIME_DAYS` is the expected end of every profile, including the 7- and 8-day units |
| AiDex | the wear time **the sensor reported** in startup `0x10`; before that the rating of its **model** (GX-01S 15, GX-02S 10, GX-03S 8, GXXXS 7 / 14 / 16 days, `AiDexWearProfile`); before that 15 days | the sensor, then the official default-parameter catalogue | `AiDexWearProfile.resolve` (sensor byte, remembered byte, model rating) |
| Anytime | CT2 and CT4: the rated life in whole days from the family's record count (7 to 15 days); CT5: **16 days 45 minutes** (7695 records x 3 minutes) | `AnytimeFamilies` (`endNumber`), `AnytimeProfile.displayLifetimeDays` | official end for CT2 / CT4, expected end for CT5 |
| MQ / Glutec | 16 days | the one model's rated life | official end = expected end |
| Ottai | the lifetime **the sensor reported** (characteristic `B8FD9848`), else the one in the imported material (cloud rated), else 15 days | the sensor, then the material | expected end from the maxActive the sensor accepted |

## What changed for an iCan sensor

Before, xDrip counted an iCan sensor against its rated life: an i3 or i6 showed "9d 5h / 15d 0h" and
Sensor Management said "Expired" on day 15 although the sensor kept streaming until about day 28. Now it
shows "/ 28d 0h" like JugglucoNG's "N / 28". The device screen has both dates: **Rated end** (start plus the
model's rated life) and **Expected end** (start plus 28 days).

Consequences of the single number:

- The "Sensor ending soon" and "Expected sensor expiry" reminders (off by default) are scheduled against the
  same 28-day horizon, so they no longer fire at the rated end of an iCan sensor. JugglucoNG's own
  warnings follow its official end; xDrip has one lifetime for all of them.
- A 7- or 8-day unit (H6, H3) also counts up to 28 days, exactly as JugglucoNG's card does.
- When an iCan reports the ENDED state at or beyond day 28, xDrip does not move the end to the observed
  one (JugglucoNG's `observedEndedStatusEndMs`); the sensor state row says "Ended" and the link problem
  "Sensor session ended".

## Verification

Never tried on a real sensor. The AiDex rated days were computed from the catalogue snapshot in JugglucoNG
(byte 4, little-endian seconds, 69 entries, every type agrees) and the model-name normalisation was checked
against a Python port of `normalizeCatalogModelName`; the Anytime values are arithmetic over the unchanged
family table (`AiDexProtocolTests`, `AnytimeProtocolTests`).
