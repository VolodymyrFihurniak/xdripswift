# Vehicle mode

Settings → Alerts and notifications → Vehicle mode. A port of xDrip+ vehicle mode (see `THIRD_PARTY_NOTICES.md`).
**Never compiled outside the CI, never tried in a car or on a phone.**

The screen opens with the state now (driving or not, since when and what noticed it) and the switch of the mode. Under it are
what changes while driving, with the alarm limits of this time of day written out (`VehicleModeFormat.raisedLimits`), and how
the phone notices: **Movement of the phone** and **Car audio** open a screen of their own with the switch, the access and the
car's name; CarPlay and a cable are recognised whenever car audio is on.

While the phone is in a vehicle, two things can change (each has its own switch, both off by default):

- **Lows sound earlier**: the Very low, Low and Predicted low alarms go off 18 mg/dL (1 mmol/L) earlier
  (xDrip+ `vehicle_mode_adjust_mgdl`). The High alarms, the chart and every upload are unchanged. The raised limit
  is also used for the Predicted low evidence check and for ending a snooze when the alarm episode is over.
- **Speak readings**: every new reading is spoken, even when Speak readings is off and outside its daily schedule.
  Language, introduction, trend, delta and the interval come from the Speak readings settings.

With vehicle mode and "Detect car audio" on, **Speak the value on connecting** (off by default) reads the newest value once when the phone
starts to play to the car, whatever the Speak readings schedule and interval say. It waits 3 seconds for the car's audio,
reads at most once in 10 minutes, and says nothing when a reading was just spoken, an alarm is sounding or the newest
reading is older than 11 minutes.

Vehicle mode also posts a notification when it starts (on by default, xDrip+ plays a chime) and repeats it
every 90 minutes of driving (on by default, evaluated at each new reading). Home shows a car symbol in the data source
row while it is on.

## How driving is detected

| Source | Switch | How |
|---|---|---|
| Motion | "Detect driving by motion" (on once vehicle mode is on) | Core Motion `CMMotionActivityManager`, the "Motion & Fitness" permission (`NSMotionUsageDescription`). `automotive` with at least medium confidence starts it. |
| Car audio | "Detect car audio" (off) | `AVAudioSession.currentRoute`: CarPlay or a wired car (`.carAudio`) by itself; a car that connects by Bluetooth by the device name the user gives (the row is pre-filled with the Bluetooth output the phone plays to now). xDrip+ `vehicle_mode_via_car_audio` + `SelectAudioDevice`. |

Either source switches the mode on; it is off when neither says "in a vehicle". Rules (`VehicleModeRules`, tested against
`tools/vehicle_mode_reference.py`):

- Only a known motion type with medium or high confidence counts (xDrip+ needs 75 of 100). The newest such sample decides.
- Walking, running or cycling ends the mode at once. A **stop** (`stationary`) ends it after five minutes: a red light does
  not, a parked car does. xDrip+ ends it on any other activity at once, but Google's recogniser keeps "in vehicle" at a
  red light and Core Motion often does not. This hold is the fork's own addition.
- No word from the motion source for 12 hours ends it (a missed stop). Every reading reads Core Motion's last 12 hours, so
  a long drive is confirmed again and a suspended app catches up at its next wake.
- Core Motion can set several flags at once; automotive wins, then cycling, running, walking, stationary.

## Where it runs

`VehicleModeManager.shared` (created in `RootApplicationCoordinator`, `start()`): live motion updates while the app runs,
`processNewReading()` before the alerts are checked at every master and follower reading, the audio route on route changes and
when the app becomes active. The Settings switches only write UserDefaults (`VehicleModeKey`); the manager looks again on any
UserDefaults change. State is one JSON (`vehicleModeState`, `VehicleModeSnapshot`) and the car's device name, both excluded from
backups. `VehicleMode` (static) is what the rest of the app asks: `isActive`, `lowAlarmValueMgDl(for:entryValue:)` (used by
`AlertKind.alertNeeded`, the Predicted low evidence check and the snooze-ends-when-resolved rule) and `speaksReadings`
(`BGReadingSpeaker`).

## Not ported

xDrip+ plots the motion type on its chart (`plot_motion`), shares it between phones (master/remote motion), starts vehicle mode
from voice commands and sends a broadcast to other apps. Not here.

## Unverified

Core Motion on a real phone (how often it reports `automotive`, whether a red light shows as `stationary`, how long the history is
kept for a suspended app), the audio route name of a real car, `routeChangeNotification` reaching a background app, notifications
while the app is in the foreground, and the settings screen (never compiled).
