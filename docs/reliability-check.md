# Time-sensitive alarms and the reliability check

Settings → Alerts and notifications → **Reliability check**. Port of the idea behind JugglucoNG `CgmReadiness.kt`
(the settings that decide whether an alarm reaches the person), with the iOS counterparts. **Uncompiled, never tried on a
phone, never signed with the new capability.**

## Why

iOS silences ordinary notifications during a Focus (Sleep, Do Not Disturb) and holds them in the notification summary when
the person chose Scheduled Summary for the app. A night low is an ordinary notification until the app says otherwise.
Before this change the main alarms in `AlertManager` set no interruption level (only the sensor-failure, expiry and
reminder notifications set `.active`).

## What changed

- `AlarmInterruptionPolicy` (end of `AlertKind.swift`, UserDefaults `alarmInterruptionPolicy`, a portable setting):
  - **Off**: every alarm is `.active`, as before.
  - **Lows and urgent alarms** (default): `.timeSensitive` for low, urgent low, urgent high, fast drop, predicted low,
    missed reading and sensor/transmitter failure (`AlertKind.isImportantForFocus`); every other alarm stays `.active`.
    A kind added later is not important until it is listed there.
  - **All alarms**: every alarm of the alarm system is `.timeSensitive`.
- `AlertKind.notificationInterruptionLevel(policy:)` is applied in `AlertManager.checkAlertAndFire` and to the one-off
  sensor failure alarm. A snoozed or rescheduled missed-reading alarm goes through the same path and keeps its level.
  When a time-sensitive alarm is raised and the system setting is not enabled, the trace file says so (`timeSensitiveSetting`,
  `scheduledDeliverySetting`).
- **No Critical Alerts**: they need Apple's approval. Time-sensitive alarms do not beat the silent switch (see Ring
  through Silent mode below for what does) or make the sound louder; the person can still switch Time Sensitive Notifications off for the app, which the screen reports.
- Entitlement `com.apple.developer.usernotifications.time-sensitive` in `xDrip/xdrip.entitlements` and
  `xDrip/xdripDebug.entitlements`. **The fastlane `identifiers` lane cannot add the capability**: the App Store Connect API
  answers "'USERNOTIFICATIONS_TIMESENSITIVE' is not a valid value for the attribute 'capabilityType'" (run 48939888100 of
  "2. Add Identifiers", 2026-12-12; the constant exists in the fastlane gem, the API does not accept it), so it is not in the lane.

## Building with the capability (one time, by hand)

The provisioning profile must contain the entitlement, otherwise signing fails with "Provisioning profile ... doesn't
include the com.apple.developer.usernotifications.time-sensitive entitlement". Before the next signed
"4. Build xDrip4iOS" of a build that has this entitlement:

1. In the Apple Developer portal: Certificates, Identifiers & Profiles → Identifiers → the app's App ID
   (`com.<TEAMID>.xdripswift`) → Capabilities → tick **Time Sensitive Notifications** → Save. Only the main app's App ID
   needs it, not the widget or the watch app.
2. Run **3. Create Certificates** (`match` with `force: true`, regenerates the profiles so they contain the entitlement).

The unit-test job builds without code signing and is not affected. Until then the screen shows "Time-sensitive alarms:
this build was signed without the capability" (`timeSensitiveSetting == .notSupported`) and iOS treats the alarms as `.active`.

## The screen

`AlarmReliabilityView` (end of `AlertsSettingsView.swift`). `AlarmReliabilityProbe` reads the settings (when the screen
opens, when the app becomes active, and once at start) and `AlarmReliabilityEvaluator` (pure, end of `AlertKind.swift`)
judges them. A change in the findings that need attention goes to the trace file once. The Alerts and notifications row shows
the number of findings and a red/orange/green dot from the last check (`AlarmReliabilityCache`).

The screen answers one question first: does an alarm get through? From the top:

- The headline names the first problem on the way, or "No obstacles found", with how many of the checks need attention.
- The way of an alarm: sensor (only when the phone reads it itself), phone, alerts, Focus, sound
  (`AlarmReliabilityEvaluator.path`). A red part stops the alarm, and what lies behind it is not reached. Focus always reads
  "look yourself", since iOS gives no API for it. So does sound, unless alarms were chosen that ring through Silent mode.
- What the app itself keeps silent counts too: an urgent low that is off, has a switched-off alarm type at this hour or is
  snoozed (`AlertManager.urgentLowState`), the quiet window and "Snooze all". The test alarm rings all the same, so the
  screen says under the button and after the tap that a real one would not (`testNote`).
- **What to fix**: numbered steps, the worst first, each with what it changes and a button to the iOS setting where there is one.
- The checks that are in order and the tips are folded; a tap shows the full text.
- **Real test in 15 seconds**: raises a test alarm of the kind urgent low with the alarm type it has now, through the same
  path as "Test alarm" on an alarm's schedule (`AlarmTestRequest`). It works before iOS 26 too. Nothing is snoozed, recorded or
  escalated, a real alarm takes its place, and the quiet window holds it back as it would a real one.

| Finding | Status |
|---|---|
| Notifications denied / not asked yet | problem (Allow button asks, or opens the notification settings) |
| Notifications provisional (delivered quietly) | warning |
| Banners or lock screen off; notification sound off | warning |
| Time Sensitive Notifications switched off by the person | problem (only while the priority is not Off) |
| Build without the capability (`notSupported`) | warning, no button |
| Priority Off | tip |
| Scheduled Summary on for the app | warning, unless the priority is All alarms and time-sensitive is on |
| Focus | tip only: iOS gives no API for the Focus that is on |
| Bluetooth permission refused / restricted; Bluetooth off | problem (only for a phone that reads a Bluetooth sensor itself, master mode) |
| Background App Refresh off or restricted | tip: the app declares only the `audio` and `bluetooth-central` background modes, no `fetch`, and Apple's Bluetooth relaunch rules (TN3115) do not depend on it |
| Low Power Mode on | warning |
| Snooze all running | warning |

## Ring through Silent mode (AlarmKit, iOS 26 and later)

A time-sensitive notification breaks through a Focus but stays silent when the silent switch is on, and a planned
notification (missed readings) cannot use the app's "override mute" player. AlarmKit alarms ring like the Clock app's
alarm whatever the silent switch and the Focus say. **Uncompiled and never tried on a phone.**

- Two alarms can ring this way, each with its own switch on the Reliability check screen, **both off until switched on**:
  urgent low and missed readings (`SystemAlarmPolicy`, UserDefaults `systemAlarmUrgentLow`, `systemAlarmMissedReading`).
  Switching one on asks for the iOS permission (`NSAlarmKitUsageDescription`). The section is hidden before iOS 26.
  "Test in 15 seconds" rings a test alarm.
- **Urgent low**: when the alarm is raised, a system alarm is set two seconds ahead, the notification is silent and the
  app's own player stops. If iOS refuses the alarm, the alarm sounds as before. A ringing alarm is not set again, and
  glucose recovering does not stop it (as with the app's repeating alarms).
- **Missed readings**: the system alarm is planned for the same moment as the notification and moved by every reading,
  so it still rings when the app no longer runs. The notification keeps its sound as a fallback. Snooze moves both.
- **Stop** on the system alarm answers the alarm (also for alarm escalation) and snoozes it: urgent low for 15 minutes
  at most, missed readings for the alarm type's snooze period (at least 5 minutes). The App Intent writes the tap down
  and `AlertManager` applies it, at once or when the app next runs.
- Opening the app, a tap or swipe on the alarm's notification and closing its snooze screen silence a ringing system
  alarm; missed readings are then planned again one alarm delay ahead.
- An alarm type without sound, the quiet window, Snooze All and a disabled alarm set no system alarm. The alarm type's
  sound is used on iOS 26.1 and later when it is a `.caf` file; otherwise the system alarm sound.
- Code: `SystemAlarmScheduling` and `AlarmKitCenter` at the end of `AlertManager.swift`, `StopSystemAlarmIntent` in
  `LiveActivityIntent.swift`. No new capability or entitlement.

To verify on a phone:

1. Switch both on, allow alarms, tap "Test in 15 seconds", set the phone to silent and lock it: it must ring.
2. **The open question is scheduling from the background**: with the app in the background and the phone locked and
   silent, stop the sensor's readings (move the phone away) and wait for the missed readings delay. The alarm must ring.
   The trace file says `planned system alarm` for every move, or `unable to plan system alarm` with the reason.
3. Raise an urgent low (set the urgent low limit above the current glucose) with the app in the background: it must ring
   once, and Stop must snooze it for 15 minutes.
4. Bring readings back while the missed readings alarm rings: it must stop by itself.

## Not done

- No Home banner for a problem (JugglucoNG shows one on the dashboard); only the settings row and its dot.
- No notification when a problem appears (notifications may be exactly what is broken).
- Not checked: NFC availability (Libre), the silent switch, the volume, whether a Focus lets the app through.

## Verify on a phone

1. Build after the portal step and "3. Create Certificates". Settings → Alerts and notifications → Reliability check: no "build without the capability" warning.
2. Turn Time Sensitive Notifications off in the system settings for the app: a red finding with an Open Settings button.
3. Turn on a Focus that allows no apps, raise a low alarm (test value or a low alarm limit above the current glucose): the
   notification must come through with Time Sensitive on and stay silent with it off.
4. Turn Scheduled Summary on for the app: warning; with "Lows and urgent alarms" a low still arrives at once.
