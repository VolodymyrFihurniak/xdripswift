# Custom reminders

Settings → Alerts and notifications → Reminders. Your own recurring reminders: change an infusion set or a pen needle, order sensors, anything you name.
Port of xDrip+ `models/Reminder.java` and `Reminders.java`; **uncompiled, never tried on a phone** (see "What is not verified").

## The screen

**Reminders** lists what is due now on top, each on a card with **Done** and **Snooze** (a long press on Snooze offers other times), then
what comes next with the day and the time left, then what is completed or off. The swipes and the menu of a long press work on all of them.
**Add quickly** opens a new reminder with the title filled in (needle, cartridge, sensor); nothing is saved until **Save**. The `+` adds one
without a title, the `…` menu pauses all reminders. The morning summary stands below with the text of your last night, or an example.

The editor is a sheet: how often (once, daily, 3 days, a week, or a period of your own), the first time and the next three dates it leads to,
the days, and how to remind. The three ways to remind are the stored "just a chime" and "no sound" switches (`CustomReminderAlertStyle`), so
reminders saved earlier keep working as they did.

## What you can set

- A title (optionally two titles that take turns each time the reminder comes back, for example "Left arm" / "Right arm").
- A first due time and a period (minutes, hours, days or weeks; at least one minute), repeating or once.
- Any day, not on weekends, or only on weekends: when a reminder comes back, a day that is switched off is skipped (xDrip+ stores these but never uses them; here they work).
- **Until I answer**: comes again after 10, 30, 60, 100 and 150 minutes. **One signal** ("just a chime"): one notification that needs no answer; a repeating chime simply moves on to its next time.
- **Quietly**: no sound, with a switch for coming only once. Read it aloud (works while the app is open), mark it on the chart (adds a note `Reminder: <title>` to your treatments when the reminder falls due; the app writes it the next time it opens).
- Pause all reminders until the next morning (10 o'clock) or until you switch them on again; "quiet from midnight to 9 am" holds alerts that fall in the night until 9.

## How it behaves on iOS

xDrip+ runs a timer: when a reminder is due it alerts, then alerts again every 10 minutes times the number of alerts so far until you swipe it. iOS cannot run code at those times in a suspended app, so everything is decided in advance:

- `CustomReminderPlanner` (pure) turns the reminders into the notifications that will be delivered: the first alert at the due time (or the end of a snooze), then, for a reminder that needs an answer, follow-ups 10, 30, 60, 100 and 150 minutes later.
- `CustomReminderScheduler.refresh` removes every pending notification whose identifier starts with `customReminder.` and adds the plan again. It runs when the app opens, after a change in the list, after Done or Snooze, and once at start-up. At most 40 notifications are pending (iOS keeps 64 for the whole app).
- **Done** on a notification or in the list: a repeating reminder moves to its next time (the first `nextDue + n × period` after now, as xDrip+ `getPotentialNextSchedule`); a one-time one is completed. A reminder more than a day overdue asks first whether to keep the old schedule or start again from now (list only).
- **Snooze**: 30 minutes by default (10 minutes, 1 hour, 3 hours or a day from the context menu). Snoozing a reminder that is not yet due postpones it.
- A reminder that fell due while the app was closed is caught up the next time it opens (`advance`): the fired count and last-fired time are updated and a chart note is written once.

## Time zone changes

A reminder that repeats every whole number of days keeps its time of day after the phone moves to another time zone or
the clocks change for summer time; a shorter period keeps its interval. After a time zone change the pending
notifications are planned again when the app notices it: while it runs, at the next reading, or when it is next opened.
Until then they ring at the old moment. A reminder that is already due, or whose new time has passed, keeps its moment.
A postponement made before the due time moves along. The morning summary's send time follows the new zone too.

## Data

`customReminders` (JSON array) and `customReminderSettings` in UserDefaults; both go into backups. Nothing is uploaded.

## What is not verified

Never compiled (CI is the first compiler), the notification actions, the quiet-night and pause rules and the follow-up chain were never tried on a phone, and `DateComponentsFormatter` wording for weeks was not checked on a device. Test expectations come from `tools/custom_reminders_reference.py` (UTC).
Not ported: per-reminder custom sounds (`sound_uri`; imported sounds are offered for alarms only), the rule that silences the alert during a phone call, and the Android notification channel.

## Morning summary of the night

Settings → Alerts and notifications → Reminders → Morning summary of the night. Off by default. A fork feature (xDrip+ and JugglucoNG have nothing like it here); **uncompiled, never tried on a phone**.

You choose when the night starts (23:00) and when the summary arrives (07:00, which is also the end of the night). The notification has no sound and reads like this:

> In range 90% · average 6.0 mmol/L
> Lowest 3.3 at 00:00 · highest 11.7 at 02:20
> Lows below 3.9: 2
> No readings for 1h

- "In range" uses the range chosen for Statistics (70-180, 70-140 or your own) and is rounded as on Home.
- A low is an episode below the low end of that range; readings at most 15 minutes apart are one episode.
- "No readings for" appears when the gaps longer than 15 minutes add up to 30 minutes or more; "Readings until HH:MM" when they stopped more than 30 minutes before the send time.
- With less than an hour of readings there is no summary.

iOS cannot run code at a set time in a suspended app, so `MorningSummaryScheduler` schedules the notification in advance and replaces it at every new reading of the night (`MorningSummaryPlanner` holds the pure rules, both at the end of `CustomReminders.swift`). It therefore arrives even when readings stop. It only knows what the app has seen: a follower without background keep-alive updates it when the app is open, and nothing is scheduled if the app did not run during the night. Test expectations come from `tools/morning_summary_reference.py`.

