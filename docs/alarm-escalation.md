# Alarm escalation: tell someone when a glucose alarm is not answered

When a low or high alarm goes off and nobody answers it for a time you choose, xDrip4iOS can send one
message to a Telegram bot or to a web address of your own, so that someone else can help. It is a port
of the **Emergency Assist** (`eassist`) feature of xDrip+ for Android
([NightscoutFoundation/xDrip](https://github.com/NightscoutFoundation/xDrip), GPL-3.0, see
`THIRD_PARTY_NOTICES.md`), with the delivery changed because iOS cannot send an SMS in the
background. Off until you switch it on.

**Status:** written without a Swift compiler and never tried on a phone, against the real Telegram
API or a real webhook. The policy, the ledger, the message text and the request body (pure parts)
have unit tests (`AlarmEscalationTests` in `xDrip Tests/OutboundApiTests.swift`) whose expected values
come from a Python port of the same logic (`tools/alarm_escalation_reference.py`). The location code,
the settings screen and the hooks in `AlertManager` have no test and are checked only by the CI compile.

## Where

Settings → Alerts and notifications → **Alarm escalation** (a screen in `OutboundApiSettingsView.swift`).
The screen is titled **If I do not answer**: a switch and an example night with times (the first alarm that is on, its
waiting time, who gets the message), one row for each alarm with − and + for the minutes, the destinations with the day and
result of their last message, **Send a test** and **Ask for help** (which asks for a confirmation), your name and the
location switch. The rules in full are behind the "?" button. The glucose limits in the example are those of the alarm's
schedule now (`AlarmLimitLookup`, connected by `RootApplicationCoordinator`).

The messages go to the destinations of the Outbound API (`docs/outbound-api.md`) that have the switch
**Send alarm escalations**. A destination can get the readings, the escalations, or both: its own
"enabled" switch is only about the readings. A destination that gets only escalations shows
"Alarm escalation only" in the list. An InfluxDB destination never gets escalations (a database holds
readings, not messages): it has no switch and `escalationDestinations()` skips it.

## What counts as "not answered"

An **episode** starts when an urgent low, low, high or urgent high alarm notification is raised at once
(an alarm with a delay set is not an episode until it is raised). It ends when:

- the alarm is **answered** (acknowledged), explicitly: snoozing it from the notification action or
  from the snooze picker, cancelling that picker, tapping the notification, opening the app (the app
  returning to the foreground), or snoozing all alarms. Swiping the notification away does **not**
  answer it. Answering any alarm of a direction answers the whole direction (urgent low and low, or
  high and urgent high);
- the **condition ends**: the alarm is switched off, or the reading no longer needs it, or a fresh
  reading is back past the alarm value by a margin (9 mg/dL, the same margin the app uses to end a
  snooze).

The time runs from the first time the alarm went off, not from the last repeat.

## When a message is sent

Checked every time a fresh reading has been checked for alarms (`AlertManager.checkAlerts`), in the
foreground or during a Bluetooth background wake. There is **no background timer** on iOS: while no
readings arrive, nothing is sent and nothing can be sent late "on time". The first reading after the
time has passed sends the message.

Same rules as xDrip+ (`since > threshold`, tested with the alarm's start time):

| Alarm | Default | Range |
|---|---|---|
| Urgent low not answered (**on**) | 60 min | 5 to 360 |
| Low not answered (**on**) | 60 min | 5 to 360 |
| High not answered (**off**) | 240 min | 5 to 720 |

- The urgent low is checked before the low, and the low before the high. Urgent high follows the high
  setting.
- **At most one message per three hours for each direction**: a low message does not hold back a
  high one, and the other way round (xDrip+ has one limit for both). The three hours start when at
  least one destination was reached.
- A message that no destination received is retried at the next reading, at most every 5 minutes,
  and does not start the three hours.
- A phone in follower mode runs the same check on the alarms it raises itself. Only the location is
  limited to a phone in master mode (a follower's location is not the wearer's), and the settings
  screen says so.

xDrip+'s `DEVICE_INACTIVITY` and `EXTENDED_MISSED_READINGS` reasons are not ported: xDrip+ defines
them but never raises them.

## The message

Like xDrip+'s: `<name> did not acknowledge a low glucose alert for 1 hour near <address> <map link>
(glucose 54 mg/dL ↓) automatic message from xDrip4iOS`. The glucose is the newest reading of the
last hour, in your unit, with the trend arrow, and its time when it is older than 10 minutes.
Without a name set the message says "Name not set".

Two more messages:

- **Send a test** (the test says it is a test, `test: true` in the webhook body, and does not
  count for the three hours).
- **Ask for help** (asks first; sends at once to every destination that gets escalations,
  whatever the settings say; xDrip+'s "requested assistance").

Telegram: a new `sendMessage` each time (never an edit of the last message, unlike the readings).
Webhook: JSON with `"schema": "xdrip.outbound.escalation.v1"`, `type` `escalation`, `event_id`,
`test`, `app`, `reason` (`did_not_acknowledge_lowest_alert`, `did_not_acknowledge_low_alert`,
`did_not_acknowledge_high_alert`, `requested_assistance`, `testing_feature`), `user_name`,
`timestamp`, `started_at`, `unacknowledged_seconds`, `message`, and when known the reading
(`glucose_mgdl`, `glucose_mmol`, `display_value`, `display_unit`, `trend`, `trend_arrow`,
`sensor_id`, `reading_timestamp`) and the place (`latitude`, `longitude`, `accuracy_m`,
`location_timestamp`, `map_url`, `address`).

## Location (optional, off)

Switch **Include the location of this iPhone** to add the place. The permission is "while using the
app" (`NSLocationWhenInUseUsageDescription`), nothing is asked in the background and no location
is tracked:

1. A one-shot `CLLocationManager.requestLocation` (8 s timeout) when the message is sent.
2. If that fails or the app is in the background without a fix, the last place seen while the app was
   open, if it is at most 6 hours old. Its time is written in the message when it is older than
   10 minutes.
3. The address from `CLGeocoder` (5 s timeout), else `GPS: 50.450100,30.523400 (+/- 20m)`.
4. The map link is `https://maps.google.com/?q=<lat>,<lon>`.

If location is denied the settings screen says so and has a button to the iPhone settings. The
message is sent without a place.

## Unverified

- Whether CoreLocation answers during a Bluetooth background wake with "when in use" access (the
  fallback to the last place exists for the case that it does not).
- Telegram and webhook delivery of this message type, and the iOS background time for the request.
- The delegate code of the locator (`@MainActor` with nonisolated delegate methods) and the whole
  screen, until the CI compiles them.
- That iOS delivers the notification default action for an alarm that was raised while the app was
  suspended in the same way as for the foreground.

## Skipped on purpose

SMS and phone calls (iOS has no background SMS), the xDrip+ phone-inactivity and
missed-readings reasons, a daily "all is well" message, an escalation to more than one level, and
sending the alarm on to the wearer's other phone.
