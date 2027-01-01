# Calibrate from meter readings

Devices → **Pens and meters** → **What to do with a value**, or Settings → Experimental features → Treatments and devices → Glucose meters → **Calibrate from meter readings**; both are the same setting.
Port of xDrip+ `bluetooth_meter_for_calibrations` (Ask me) and `bluetooth_meter_for_calibrations_auto` (Automatic).
**Never compiled, never tried with a real meter or sensor.** Code: `MeterCalibration`, `MeterCalibrationStore`
(`xDrip/Managers/Therapy/ExperimentalTherapy.swift`), `evaluateMeterCalibration` and the meter value in
`requestCalibration` (`RootApplicationCoordinator.swift`). Tests: `MeterCalibrationTests`, numbers from
`tools/meter_calibration_reference.py`.

## What it does

A paired Bluetooth meter (see "Glucose meters" in `docs/experimental-features.md`) is read when xDrip opens (at most every 30
minutes) or with **Read now**. Its new readings are saved as BG checks as before. With the setting on, the **newest** new reading of
that read also becomes a *candidate*, kept in UserDefaults until it is dealt with (xDrip+ looks at the newest record of a read only):

| Mode | What happens to the candidate |
|---|---|
| Off (default) | Nothing. |
| Ask me | The calibration prompt opens at once with the meter's value filled in and a line "From <meter>: <value>, measured at <time>"; confirming calibrates as if the value had been typed. |
| Automatic | The reading waits for the sensor reading that goes with it (about 10 minutes after the measurement, within 5 minutes either way, xDrip+ `estimatedInterstitialLagSeconds` and `DEXCOM_PERIOD`), then calibrates without asking if the trend is steady and the sensor is not noisy. |

Only for the sensors whose own mg/dL value a fingerstick moves in the app (`getCalibrator`: `Sibionics2XDripCalibrator`, so Sibionics 1/2,
iCan, AiDex, Anytime, Ottai, CareSens Air), in master mode. MQ is left out on purpose: its driver applies the fingerstick itself.
Dexcom, Libre and the others keep the manual calibration only.

## Rules (`MeterCalibration.decide`)

All of these are checked first, for both modes, in this order; the reading is dropped with that reason:

1. more than 10 minutes ahead of the phone's clock (a reading up to 10 minutes ahead counts as taken now, xDrip+ `BloodTest.create`);
2. more than 12 hours old (`evaluateLastRecords`);
3. outside 40 to 400 mg/dL (`createFromCal`);
4. not newer than the last calibration of the sensor (`evaluateLastRecords`).

Then, **Ask me**: dropped when the reading is more than 20 minutes old, otherwise the prompt.

**Automatic**: dropped when the sensor has no calibration yet (xDrip+ also does nothing then; the first calibration is yours) or the last
calibration is less than an hour old (`opportunisticCalibration`). Then, with `latest` the newest visible sensor reading of the last 30 minutes:
no reading, or `latest` earlier than measurement + 10 min − 5 min: wait for the next sensor reading; `latest` later than measurement + 10 min
+ 5 min: dropped ("no steady, quiet moment came within 15 minutes"); in between: calibrate when the trend is steady and the noise not
bad, otherwise wait for the next sensor reading, until the window is over. The reading is checked again after every new sensor reading.

"Steady" and "noise" are the Home calibration guidance (`CalibrationReadinessEvaluator`): the slope over the last 30 minutes and between
its end points is at most 1 mg/dL per minute (the same limit as xDrip+ `isSlopeFlatEnough`, which looks at one reading's slope), at least
5 readings over at least 20 minutes, the newest one at most 15 minutes old; the sensor noise is not "very high", "extreme" or "flatline".

## Where it differs from xDrip+ (on purpose)

xDrip4iOS makes a calibration from the **latest** sensor reading and stamps it with the current time (`Calibrator.createNewCalibration`).
xDrip+ can pair a meter value with an older sensor reading and stamp the calibration with the measurement time (`Calibration.create`
with a time offset). Porting that would mean a new calibrator entry point and a re-evaluation of the readings in between, which cannot
be tested without a device, so instead:

- Ask me opens the prompt only for a reading at most 20 minutes old (xDrip+: 12 hours);
- Automatic uses the sensor reading in the 5 to 15 minute window after the measurement and gives up when that window has passed
  (xDrip+ picks the reading at measurement + 10 minutes however late it runs).

So Automatic needs the meter to be read within about 15 minutes of the measurement, which on iOS means opening xDrip (or tapping Read now)
soon after measuring: there is no background connection to a meter.

The value is passed to `submitCalibrationValue` in mg/dL (`valueInMgDl`), so there is no round trip through mmol/L.
The calibration then follows the normal path (`calibrationsForCurveFitting`, the weighted curve, Nightscout and Dexcom Share uploads,
the chart), so it can be deleted from the calibration history like any other.

## What you see

The meter screen shows the result of the last candidate: calibrated, asked, failed, or not used and why (`MeterCalibrationOutcome`,
`MeterCalibration.reasonText`). The developer trace has `in evaluateMeterCalibration, ...` lines. The waiting reading, the newest handled
measurement time and the last outcome are in UserDefaults (`experimentalMeterCalibrationPending`, `...Handled`, `...Outcome`) and are not
part of a backup. A reading that is not newer than the newest handled one is never offered again (a deleted BG check that a later read
brings back).

## Unverified

Everything: the prompt, the 5 to 15 minute window with real sensors (a 5-minute sensor has two readings in it, a 1-minute one ten), the
calibration guidance as a gate (stricter than xDrip+'s single-reading slope: it may rarely let a reading through), and a meter read that
arrives while the app is in the background. Not ported from xDrip+: calibration with a time offset, the Dexcom native calibration pipe, the
Home dialog offering to switch Automatic on, undo/redo, accuracy statistics.
