# Calibration data, and calibrating from the journal

Two things from Glucy's "what else to port" list: a screen with the calibration points and how well they fit, and the offer of a
calibration when a blood glucose check is entered in the journal. **Never compiled by Xcode, never tried on a phone or a sensor.**
The logic (not the screens) was type-checked and its tests run with Swift on Linux against stand-ins for Core Data.

## New calibration

Press and hold the sensor button on **Home**, or open the sensor screen and tap **Calibrate** there. The screen shows the fingerstick and
the sensor next to each other, how far apart they are and the sensor's last half hour. Under them stands the verdict:

- **A good time**, or **Better to wait** with the reasons: trend (with the change over about 15 minutes), noise, the value itself and the
  difference. The rules and limits are those of `CalibrationReadinessEvaluator`, unchanged. **Check the value** = everything is steady
  but the difference is above the recommended limit; the question before such a calibration is the same as before.
- While it is better to wait, **Remind later** (15, 30 or 60 minutes) stands next to **Calibrate anyway**. The reminder is one
  ordinary notification (`CalibrationReminder`); a new one replaces it and a calibration removes it.

## Calibrations screen

**Home**, sensor button, the **Calibration** row. One screen for the list and the fit, where the app applies
calibrations itself: Sibionics 1 and 2 (both calibration methods), Sibionics GS3 China, iCan, AiDex, Anytime, Ottai and CareSens Air.
The other sensors keep the plain list with slope and intercept (`CalibrationHistoryView`). MQ and SmartGuide take a fingerstick in
the sensor driver and have neither.

- **Points used** (out of all when they differ), **mean error** and **largest**: how far the current calibration is from the
  fingersticks of the used points (the calibrated value of each point's sensor value, minus the fingerstick).
- **Sensor and meter**: sensor value against fingerstick. The dashed line is "no correction", the blue curve is what a new reading
  goes through, and the orange lines show how far the curve misses each used point. A hollow point is switched off, a grey one is no
  longer used.
- **Points**: one row each with the date, sensor value, fingerstick, error and a switch. **Not used any more** = older than the
  history the calibration method counts (xDrip+ fits its newest curve with the fingersticks of the four days before it). The first
  calibration of a sensor is one point (it is stored as two rows five minutes apart, and both go when the point is deleted).

**The switch** leaves a point stored but out of every curve and reading. **Tap** a point to change the fingerstick value or the time
(the sensor value measured then is shown, and saving needs a reading within ten minutes of it). A change recalculates the readings
since the earliest changed point from their stored sensor value and replaces them in Nightscout and Apple Health, as deleting does.
Calibrations already uploaded are not sent again. Sensor accuracy (Statistics, Sensor history) counts a switched-off point's
fingerstick as an ordinary check again.

**Swipe** a point to delete it, or use **Delete All Calibrations** at the bottom; both ask first. **+** enters a new calibration.

The switched-off points are kept in UserDefaults (`disabledCalibrationIds`, backed up), so there is no Core Data model change.
Calibrations made while a point is off are fitted without it.

## Calibrating from the journal

**Settings → Experimental features → Treatments and devices → Calibrate from journal checks**, off by default. With it on, a blood
glucose check typed in the Treatments tab, dictated, or logged by Siri or Shortcuts opens the calibration prompt with its value and
"From the journal: …, measured at …". Nothing is calibrated until you confirm. Glucy can also calibrate from the journal on its own;
this fork only offers.

The prompt opens after the sheet that saved the check closes, or, for Siri and Shortcuts, when the app is next opened. It is offered
only when:

- the check is at most 20 minutes old (at most 5 minutes ahead of the clock) and between 40 and 400 mg/dL;
- it is newer than the last calibration, and not the same value (within 2 mg/dL) as a calibration made in the last 30 minutes;
- the calibrate button would take a value: master mode, a sensor that accepts calibration (and, unless it gives finished values, a
  first calibration already done).

A check read from a meter is not offered here; the meter has its own setting (`docs/meter-calibration.md`). Checks from
Nightscout or pens are not offered either.

## Code and tests

`Sibionics2Calibrator.swift` (`CalibrationData`, `Sibionics2CalibrationEditing`, `Sibionics2CalibrationRecalculation`,
`CalibrationDisabledStore`), `CalibrationHistoryView.swift` (the screens), `JournalCalibration` in `ExperimentalTherapy.swift`,
`evaluateJournalCalibration` in `RootApplicationCoordinator.swift`. Tests: `Sibionics2RegistrationAndDeliveryTests` (numbers from
`tools/calibration_data_reference.py`) and `JournalCalibrationTests`.

Also fixed here: deleting calibrations showed "Calibration is temporarily unavailable." after every successful deletion and left the
list unchanged (an optional-chaining mistake, in build 7.4.0 (45)).
