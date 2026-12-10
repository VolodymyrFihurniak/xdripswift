# Sensor accuracy against fingersticks

Statistics → CGM data → **Sensor accuracy** (no setting, shown when the period holds at least one blood glucose check). It is a port of
the accuracy evaluation of xDrip+ (`models/Accuracy.java`, `BloodTest.evaluateAccuracy`; GPL-3.0, see `THIRD_PARTY_NOTICES.md`), extended
with MARD and the 15/15 and 20/20 shares. **Written without a compiler and never tried on a phone**: the first compile is the CI.

## What is compared

- **Checks**: `BgCheck` treatments of the selected period (typed in the treatment editor, delivered by a meter, or imported from Nightscout),
  not deleted, between 40 and 500 mg/dL.
- **Readings**: the displayed values of the same period (`finalValue`, as the other Statistics cards), cadence-suppressed readings left out.
- **Pairing** (xDrip+): the check is compared with the reading shown **10 minutes after it**
  (`AddCalibration.estimatedInterstitialLagSeconds` = 600 s, glucose in the tissue trails the blood). The nearest reading within 5 minutes
  of that time is used (`BgGraphBuilder.DEXCOM_PERIOD`). A check from the last minutes has no reading yet and is waited for, not counted.
- **Calibrations are not references.** A check that was also entered as a calibration (a calibration within 10 minutes whose value differs by
  at most 2 mg/dL) is left out and counted ("N checks were also entered as calibrations"): the sensor was adjusted to it, so the reading after it
  proves nothing. Enter fingersticks that you do not calibrate with as BG checks; a fingerstick typed only as a calibration is not a check.

## Numbers

| Value | Meaning |
|---|---|
| MARD | mean of |sensor − meter| / meter, in percent |
| Mean difference | mean of |sensor − meter| (xDrip+ "mean", the number in its status line), in the display unit |
| Bias | mean of sensor − meter; negative = the sensor reads lower (xDrip+ "signed mean") |
| Within 15/15, 20/20 | share of readings within 15 (20) mg/dL of the meter while it shows under 100 mg/dL, within 15 % (20 %) from 100 (ISO 15197 and the Dexcom definition) |
| Tendency | xDrip+ `signed_ratio`: \|bias\| / mean difference. From 90 % up (and at least 3 checks) every error points the same way: "reads lower/higher" |

The card shows the values over all sensors of the period, then one row per sensor (newest first): the source (for example "Sibionics 2"), the
sensor's start date, its **glucose model** and, when the sensor has calibrations with a curve, its **calibration mode**, the MARD and the number of checks.

## Which model a sensor ran with

A stored reading does not say which glucose model or calibration mode made it, so `RootApplicationCoordinator.recordSensorAccuracyLabel` writes
the source, `Sibionics2GlucoseModel` and `Sibionics2CalibrationMode` of the active sensor into `SensorAccuracyLabelStore` (UserDefaults
`sensorAccuracyLabels`, 40 sensors, written only when the label changes) every time readings arrive. Changing a Sibionics glucose model replays the
sensor's whole history under the new model, so the label of a sensor is always the model that produced the readings now stored. Consequences:

- Changing the model of a sensor re-evaluates **its old checks** under the new model: switch, open Statistics, compare. The previous model's
  result is not kept (xDrip+ keeps one row per algorithm; the fork does not).
- A sensor that was never active since this feature exists has no remembered label: its row shows "Sensor" and its start date only.
- xDrip+ evaluates its calibration plugins side by side on the same reading. That is not ported; the fork compares the stored value only.

## Not ported

xDrip+ stores an `Accuracy` row per blood test and algorithm; the fork derives everything from stored readings and checks each time Statistics
loads (like `BloodTest.evaluateAccuracy`), so nothing needs migrating. The status line, the broadcast report and the PDF report do not show it.

## Tests

`SensorAccuracyTests` (at the end of `xDrip Tests/GMIStatisticsTests.swift`) use numbers from `tools/sensor_accuracy_reference.py`, a Python port of
the same arithmetic. Not covered: the Core Data fetches in `StatisticsManager.makeSensorAccuracy` and the card.
