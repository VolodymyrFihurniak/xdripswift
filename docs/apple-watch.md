# Apple Watch: treatments, alarms, readings and calibration

Ports of the Wear OS features of Glucy (formerly JugglucoNG), including #1248 "Show journal entries on Wear
charts and add quick carb logging". **Uncompiled, never tried on a watch.** The watch app and the iPhone app come
from the same build.

## Main page

- **+** beside the time logs carbs or insulin. The sheet shows the current glucose and the insulin on board, and the button
  that saves names the amount.
- The chart has the target range as a band and follows the iPhone's chart style, line or points. A swipe changes its hours.
- Insulin and carbs on board stand under it, with the sensor's time left. The sensor's own row shows only while it has more to
  say: a followed person's connection, sensor noise, direct collection or no data source.
- After 11 minutes without a reading the value is crossed out, the minutes stand beside it on red, and the last value with its
  time is under the chart.

## Log carbs and insulin

**+** on the main page, or one swipe above it, where the last entry of each kind and the state of the alarms are shown too.

- **Carbs** (1 to 300 g, starts at 20; − and + change 5, the Digital Crown 1) and **Insulin** (0.1 to 50 U,
  starts at 2; − and + change 0.5, the Crown 0.1). Insulin is only recorded, nothing is delivered.
- The iPhone saves the entry as an ordinary treatment: it goes to Nightscout and counts in IOB and COB like one
  typed on the iPhone.
- Below the buttons is the iPhone's list of treatments of the last 12 hours. An entry the iPhone has not saved
  yet says it is waiting. Only entries logged on the watch can be deleted from it (tap one).
- An entry made while the iPhone is out of reach is delivered later: the watch keeps sending it for 3 days and
  the iPhone applies it once.

## Chart marks

The watch chart marks the iPhone's treatments when **Settings → General → Home Screen → Therapy** is on (the small-dose
settings apply too). Notes are drawn as symbols without text. Entries still waiting are not drawn.

## Snooze alarms

**Alarms**, on the same page: all alarms or one of the enabled ones, for 15 minutes to 4 hours, or end a snooze.
The iPhone must be reachable, nothing is queued. A snooze from the watch counts as answering the alarm, so alarm
escalation stops.

## Big number

The value with its arrow, the change with the minutes it took, the age of the reading and the line of the last hour over your range. After
11 minutes without a reading the value is crossed out, after 20 dashes stand in its place.

## Readings and sensor

One page after the large number: the sensor's name, its term as a ring with the day it ends, whether readings arrive, a noisy
signal, the sensor problem the iPhone shows, and the newest 48 readings with the change from the one before (no
change is shown across a gap of more than 16 minutes).

## Calibrate

The **Calibrate** button is on that page when the iPhone can calibrate now: this iPhone reads the sensor itself,
the sensor takes a calibration, and a sensor calibrated from raw values already has its first calibration from the
iPhone. The value applies to the latest reading, exactly like a calibration typed on the iPhone, and only while the
iPhone is reachable. If the readings are not steady or the signal is noisy, the confirmation says so.

Code: `xDrip/Managers/Watch/WatchState.swift` (shared types), `WatchManager.swift`,
`xDrip Watch App/Views/RootView.swift`; tests `WatchTreatmentTests` and `WatchTreatmentRecorderTests` at the end
of `xDrip Tests/DirectWatchBridgeTests.swift`, numbers from `tools/watch_treatment_reference.py`.
