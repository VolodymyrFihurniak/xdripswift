# Control Center buttons

Four controls for Control Center, the Lock Screen and the Action button, on iOS 18 or later.
**Never compiled outside the CI, never tried on a phone.**

| Control | What it does | Unlocked phone | Setting of the control |
| --- | --- | --- | --- |
| **Log carbs** (button) | Opens the app on a new carbs entry. | yes, to open the app | none |
| **Snooze all** (toggle) | The same Snooze All as in the app: silences alarms for the chosen time; off ends it. | yes | Duration: 30 minutes, 1 hour (default), 2 or 3 hours |
| **Quiet window** (toggle) | The [quiet window](experimental-features.md#quiet-window): starts it for the chosen time, off ends it. With restricted mode on, it can only be ended (the control shows Locked). | yes | Duration, as above |
| **Speak readings** (toggle) | The Speak readings setting. | no | none |

The quiet window is what the quick settings tile of Glucy (formerly JugglucoNG) switches.

While Snooze all or the quiet window runs, its control shows until when ("Until 14:30").

## Adding them

- **Control Center**: open it, touch and hold an empty area (or tap **+** at the top), tap **Add a Control** and
  search for the app.
- **Lock Screen**: touch and hold the Lock Screen → **Customize** → **Lock Screen**, remove one of the bottom
  buttons and add the control.
- **Action button**: Settings → **Action Button** → **Controls**.

## How it works

The app writes what the controls show (`ControlCenterState`) to the app group, and reloads them when it changes: when
Snooze All, the quiet window, Speak readings or the restricted mode PIN change, at every new reading and when the app
comes to the front. A window that ran out therefore shows as off at the next reading or the next time the app is open,
not to the second.

The controls' actions run in the app, which iOS starts in the background if needed. Snooze All stops a sounding alarm
and answers the alarm escalation exactly as in the app. Starting a quiet window posts the usual notice. The speech
shortcuts for Siri and Shortcuts are unchanged; **Log carbs** as a shortcut still asks for the grams and saves them
without opening the app, which a control cannot do.

Code: `ControlCenterState` and the intents in `Managers/Widgets/WidgetSharedUserDefaultsModel.swift`, the controls in
`xDrip Widget/XDripWidgetBundle.swift`, `ControlCenterController` at the end of `AppShortcuts.swift`.
