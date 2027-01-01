# Alarm screen

When an alarm fires while the app is open, or you tap its notification, a full screen shows:

- the name of the alarm, in red for a low, orange for a high and blue for the others,
- the current value with its trend arrow, the age of the reading and the change since the one before,
- the last 3 hours on a chart,
- for a low, the active insulin and **Log carbs**, which opens the carbs form and snoozes nothing,
- one large **Snooze** button with the snooze period of the alarm type,
- five more periods one tap away, and **Other Time…** for the full list,
- **Close without snoozing**, which stops the sound and snoozes nothing, so the alarm can ring again.

A predicted or persistent alarm also shows its forecast under the name.

## One-tap periods

| Alarm | Periods |
| --- | --- |
| Very low, low, predicted low, fast drop | 10, 15, 30, 45 min, 1, 2 h |
| Very high, high, predicted high, persistent high, fast rise | 30 min, 1, 2, 4, 6, 8 h |
| Everything else | 15, 30 min, 1, 2, 4, 8 h |

The grid holds the first five of these, without the period already on the large button. Low alarms offer short periods
only, so a long snooze on a low takes the extra step through **Other Time…**.

## Settings

**Settings → Alerts and Notifications → Large Snooze Screen** is on by default and shows this screen. Turn it off to get
the compact picker instead. Snoozing in advance from the Snooze screen keeps its wheel picker.

The layout follows the alarm screen of [Glucy](https://github.com/ctqvva/Glucy), formerly JugglucoNG.
