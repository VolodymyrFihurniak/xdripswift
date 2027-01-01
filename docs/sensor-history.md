# Sensor history

Sensor management → **Sensor history** (also without a connected transmitter). Every sensor the app started, newest first (the last 60):
how long it worked, how close it was to the glucometer and where it was worn. **Written without a compiler and never tried on a phone**:
the first compile is the CI.

## The page

On top: how many sensors, how long they worked on average and their MARD. Then one bar for each sensor against its term, blue when it
worked its term and orange when it ended over a day early, and the same numbers for each type. The term is what the sensor itself reports
(`SensorAccuracyLabel.lifeDays`); an older sensor takes it from another one of its type, and without any the bar has no term.

## What a row shows

| Value | Source |
|---|---|
| Name | source remembered while the sensor was active (`SensorAccuracyLabelStore`), else "Sensor" |
| Worked for | from the start to now (active sensor), else to its **last reading**; never later than the stop. Without stored readings, to the stop (or the next sensor's start) |
| Accuracy | MARD and the number of checks, the same pairing as Statistics → Sensor accuracy (`docs/sensor-accuracy.md`) |
| Site | `SensorSiteLogStore` (the last 30 sensors) |

Tapping a row shows the start, stop and last reading, the algorithm, all accuracy numbers (mean difference, bias, 15/15, 20/20) and lets you set
the site of that past sensor.

A stopped sensor that ran for less than an hour without any reading was a start by mistake and is not listed. A restarted session (Dexcom G6 stop and
start on one physical sensor) is two rows: the app stores sessions, not physical sensors.

## Kept after the data cleanup

Automatic cleanup removes readings and blood glucose checks older than the retention period (90 days by default), so accuracy of older sensors
could no longer be computed. `SensorHistoryStore` keeps, per sensor, the compared pairs (check time, reading time, both values) and the last
reading time in `Application Support/sensor-history.json`. It is written when the history is opened and before the automatic cleanup runs
(`HouseKeeper`).

- A kept pair counts only while its check is older than the oldest sensor reading still stored. A check you delete inside the stored range
  disappears from the history too.
- Data removed by hand in Data management is not snapshotted first; a sensor keeps what was saved the last time.
- The file is not part of backups: a restored backup has no sensors to attach it to.
- Sensors cleaned up before this feature existed show dates and duration only.

Code: the second half of `xDrip/SwiftUIViews/Sensor/SensorSiteLog.swift`. Tests: `SensorHistoryTests` in `xDrip Tests/SensorSiteLogTests.swift`,
numbers from `tools/sensor_history_reference.py`.
