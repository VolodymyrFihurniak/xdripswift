# Alarm voice, sounds and notifications

Under **Settings → Alerts and Notifications**. Ideas from [Glucy](https://github.com/ctqvva/Glucy), formerly
JugglucoNG. Everything here is off until you switch it on. **Never compiled outside the CI, never tried on a phone.**

## Spoken alarms

**Alarms → Speak alarms.** A fired glucose alarm is also read aloud, its name and the value, about 3 seconds after its
sound starts. The voice is heard even in Silent mode, and a sound the app plays itself is turned down while it speaks.

- Read aloud: urgent low, low, high, urgent high, fast drop, fast rise, predicted low, predicted high and persistent
  high. Not read aloud: missed readings, calibration, battery, Not Looping and sensor warnings.
- Nothing is said for an alarm type without a sound, during the quiet window, while a more urgent alarm keeps sounding,
  or when the alarm rings through Silent mode as a system alarm.
- The voice uses the language of **Speak readings**. The language row shows while either switch is on.

## Alarm types

**Alarms → Alarm Types.** Each type names the alarms that use it, its sound, and whether it is heard while the phone is muted.
**▶** plays it as the alarm would sound. Inside a type a few sounds can be chosen at once, and the sound plays when you pick
it; **All sounds** has the rest. A type can be deleted only while no alarm uses it.

## Your own alarm sound

**Alarms → Alarm Types → Own sounds → Add from file**, also inside each type. Any audio file iOS can read, with one or two channels.
The first 30 seconds are converted to a sound iOS can play for a notification. It is listed above the built-in sounds in
the **Sound** list of every alarm type. Swipe a sound to delete it; alarm types that used it then play the xDrip sound.

- Imported sounds are not part of a backup. A restored alarm type plays the xDrip sound until the file is added again.
- An alarm that rings through Silent mode as a system alarm plays the iOS alarm sound instead.

## Vibrate first

**Alarms → Vibrate first**: Off (default), 5, 10 or 20 seconds. An immediate alarm only vibrates that long before it
sounds, so it can be answered without waking anyone. Answer in time and no sound is played. Urgent Low always sounds at
once. It applies to alarm types that vibrate and have a sound, not to planned alarms such as missed readings, and not to
system alarms.

An alarm type that does not override mute gets two notifications: a silent one, then one with the sound.

## Test an alarm

**Alarms → Alarms → an alarm → a time → Test alarm**, offered while the alarm is on: now, or in 10 seconds so you can lock
the phone first. The test arrives as the real alarm would (notification marked TEST, sound, vibration, voice, system
alarm). Nothing is snoozed or recorded, the sound stops by itself after 30 seconds, and a real alarm takes its place at
once. There is no test while a real alarm is sounding.

## Repeat only after recovery

**Alarms → Repeat only after recovery.** Without it an alarm repeats after its snooze for as long as glucose stays past
the alarm value. With it, a Low or High alarm that was snoozed or closed stays quiet until glucose is back past the value
by 9 mg/dL (0.5 mmol/L), or readings stop for more than 30 minutes.

- Urgent Low always repeats after its snooze. Answering it also quietens Low.
- Answering Urgent High also quietens High. Persistent High has its own episode.
- Other alarms (fast drop, predicted low and so on) are not affected.

## Sound when the sensor connects

**Notifications → Sound when the sensor connects** (not for followers). A short chime and a notification when the CGM
connects for the first time, or after at least 11 minutes without a connection or a reading. It is an ordinary
notification, so the silent switch and a Focus apply to it.

## IOB and COB in the glucose notification

**Notifications → IOB and COB**, shown while **Glucose Notifications** is on. Adds insulin and carbohydrates on board
under the value: xDrip's IOB and COB estimate (or the pump or AID system's), never the remote values of another phone.
With the experimental insulins on, xDrip's IOB comes from the insulin curves, the same number as the Home IOB capsule.
A value that is not available is left out.
