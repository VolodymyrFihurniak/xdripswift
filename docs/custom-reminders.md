# Custom reminders

Settings → Alerts and notifications → Reminders. Your own recurring reminders: change an infusion set or a pen needle, order sensors, anything you name.
Port of xDrip+ `models/Reminder.java` and `Reminders.java`; **uncompiled, never tried on a phone** (see "What is not verified").

## What you can set

- A title (optionally two titles that take turns each time the reminder comes back, for example "Left arm" / "Right arm").
- A first due time and a period (minutes, hours, days or weeks; at least one minute), repeating or once.
- Weekdays and weekends switches: when a reminder comes back, a day that is switched off is skipped (xDrip+ stores these but never uses them; here they work).
- "Just a chime": one notification that needs no answer; a repeating chime simply moves on to its next time.
- No sound, read it aloud (works while the app is open), mark it on the chart (adds a note `Reminder: <title>` to your treatments when the reminder falls due; the app writes it the next time it opens).
- Pause all reminders until the next morning (10 o'clock) or until you switch them on again; "quiet from midnight to 9 am" holds alerts that fall in the night until 9.

## How it behaves on iOS

xDrip+ runs a timer: when a reminder is due it alerts, then alerts again every 10 minutes times the number of alerts so far until you swipe it. iOS cannot run code at those times in a suspended app, so everything is decided in advance:

- `CustomReminderPlanner` (pure) turns the reminders into the notifications that will be delivered: the first alert at the due time (or the end of a snooze), then, for a reminder that needs an answer, follow-ups 10, 30, 60, 100 and 150 minutes later.
- `CustomReminderScheduler.refresh` removes every pending notification whose identifier starts with `customReminder.` and adds the plan again. It runs when the app opens, after a change in the list, after Done or Snooze, and once at start-up. At most 40 notifications are pending (iOS keeps 64 for the whole app).
- **Done** on a notification or in the list: a repeating reminder moves to its next time (the first `nextDue + n × period` after now, as xDrip+ `getPotentialNextSchedule`); a one-time one is completed. A reminder more than a day overdue asks first whether to keep the old schedule or start again from now (list only).
- **Snooze**: 30 minutes by default (10 minutes, 1 hour, 3 hours or a day from the context menu). Snoozing a reminder that is not yet due postpones it.
- A reminder that fell due while the app was closed is caught up the next time it opens (`advance`): the fired count and last-fired time are updated and a chart note is written once.

## Data

`customReminders` (JSON array) and `customReminderSettings` in UserDefaults; both go into backups. Nothing is uploaded.

## What is not verified

Never compiled (CI is the first compiler), the notification actions, the quiet-night and pause rules and the follow-up chain were never tried on a phone, and `DateComponentsFormatter` wording for weeks was not checked on a device. Test expectations come from `tools/custom_reminders_reference.py` (UTC).
Not ported: per-reminder custom sounds (`sound_uri`: iOS notification sounds must be bundled with the app), the rule that silences the alert during a phone call, and the Android notification channel.
