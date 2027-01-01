# Features and where to find them

Features this fork adds on top of xDrip4iOS. Everything that sends data elsewhere is off until you
set it up, except where noted. Many features have not been tried on real hardware or services; the
linked page says what is unverified.

## The Settings screen

Settings fits one screen: one row per group, and each group opens its own screen with its settings. **General** holds what was
under General before (screen, ranges, therapy, statistics). The search field finds a setting on any of these screens.

- **General → Glucose ranges** shows the limits on one scale and the last day coloured by them. **Treatments** draws how long
  insulin and food act.
- **Data source** starts with who wears the sensor: you, or someone you follow. Then come the service, the therapy data and
  work in the background.
- **Sharing and Services** lists what sends now, with its last result, and keeps the rest as small cards by purpose.
- **Data Management** has the copy on top, then what is stored and how long it is kept. Keeping less asks first.
- **Experimental features** starts with what is on for you, then a few things worth trying, then every theme. It has its own
  search field.
- **About xDrip4iO5 and Help** has the version, what happened in the last day, a check of the phone's settings, the report for
  the developer, and Advanced Settings.

## Settings shown for your sensor

Settings hides what your sensor or follower source cannot use. A hidden setting comes back with the
right sensor, and all of them show while **Settings → About xDrip4iO5 and Help → Advanced Settings → Show Advanced** is on.

| Setting | Shown |
| --- | --- |
| **Sharing and Services → Dexcom Share** | in master mode with a Dexcom sensor, or once the upload is on or has a receiver serial number |
| **Experimental features → Trend** | in master mode, or while the trend engine is on |
| **Experimental features → Chart and Home → Likely range around readings** | in master mode with Sibionics 1 or 2 |
| **Calibrate from meter readings** | in master mode with Sibionics, GS3 China, iCan, AiDex, Anytime, Ottai or CareSens Air, or while it is on |
| **Show the main phone's IOB and COB** | when following Nightscout, or while it is on |
| **Sharing and Services → Nightscout → What to send → Upload Every Reading** | everywhere except when following Nightscout |
| **Sensor Noise** (chart setting), sensor health notifications | in master mode |
| Alarms for sensor failure, calibration, transmitter battery and not looping | when the alarm can fire: a follower has no sensor or transmitter, and not looping needs an AID follow type |

## Alarms and reminders

Under **Settings → Alerts and Notifications**.

**Alarms → Alarms** starts with the day on the glucose scale: the limits of the low and high alarms through the day and the
hours when they are silent. Alarms that are off are folded into one row, but never Low and Very low. An alarm's own page has
the periods as a strip, − and + for the limit, and how often it would have sounded in the last days.

| Feature | Where | More |
| --- | --- | --- |
| Predicted low, predicted high and persistent high alarms | **Alarms** | [Experimental features](../experimental-features.md) |
| Full screen for a fired alarm: value, 3-hour chart and large snooze buttons (on by default) | **Large Snooze Screen** | [Alarm screen](../alarm-screen.md) |
| Alarms read aloud with their name and value | **Alarms → Speak alarms** | [Spoken alarms](../alarms-and-notifications.md#spoken-alarms) |
| Your own alarm sound from an audio file | **Alarms → Alarm Types → Own sounds** | [Own sound](../alarms-and-notifications.md#your-own-alarm-sound) |
| See what an alarm type means (who uses it, its sound, whether the mute switch silences it) and hear it | **Alarms → Alarm Types** | [Alarm types](../alarms-and-notifications.md#alarm-types) |
| Vibrate first, sound a few seconds later | **Alarms → Vibrate first** | [Vibrate first](../alarms-and-notifications.md#vibrate-first) |
| Try an alarm the way it arrives | **Alarms → Alarms → an alarm → a time → Test alarm** | [Test an alarm](../alarms-and-notifications.md#test-an-alarm) |
| Low and High repeat only after glucose recovered | **Alarms → Repeat only after recovery** | [Repeat after recovery](../alarms-and-notifications.md#repeat-only-after-recovery) |
| A chime when the sensor connects again | **Notifications → Sound when the sensor connects** | [Sensor sound](../alarms-and-notifications.md#sound-when-the-sensor-connects) |
| IOB and COB in the glucose notification | **Notifications → IOB and COB** | [Notification](../alarms-and-notifications.md#iob-and-cob-in-the-glucose-notification) |
| Check that alarms can reach you (permissions, sound, Bluetooth), and raise a test alarm on a locked phone | **Reliability check** | [Reliability check](../reliability-check.md) |
| Ring urgent low and missed readings through Silent mode (iOS 26 or later, off by default) | **Reliability check** | [Silent mode](../reliability-check.md#ring-through-silent-mode-alarmkit-ios-26-and-later) |
| Higher low alarms and spoken readings while driving; the value read on connecting to the car | **Vehicle mode** | [Vehicle mode](../vehicle-mode.md) |
| Message someone when a glucose alarm is not answered (needs an Outbound API destination) | **Alarm escalation** | [Alarm escalation](../alarm-escalation.md) |
| Your own recurring reminders (daily ones keep their time after a time zone change) | **Reminders** | [Reminders](../custom-reminders.md) |
| A morning notification that sums up the night (off by default) | **Reminders → Morning summary of the night** | [Morning summary](../custom-reminders.md#morning-summary-of-the-night) |
| Smart alarms (fewer alarms while glucose is already turning back) and a quiet window (lows still sound) | **Settings → Experimental features → Alarms** | [Experimental features](../experimental-features.md#smart-alarms), [Quiet window](../experimental-features.md#quiet-window) |

## Sharing and services

Under **Settings → Sharing and Services**.

| Feature | Where | More |
| --- | --- | --- |
| Upload every reading instead of one in 5 minutes (**on by default** in this fork, also for Apple Health and Dexcom Share) | **Nightscout → What to send**, and the settings of each service | |
| Send stored history to Nightscout again | **Nightscout → Send History Again** | [Backfill](../nightscout-backfill.md) |
| Follower reads through Nightscout API v3 | **Nightscout → More → Use API v3** | [API v3](../nightscout-api-v3.md) |
| Telegram bot, JSON webhook, InfluxDB | **Outbound API** | [Outbound API](../outbound-api.md) |
| Upload to Tidepool | **Tidepool** | [Tidepool](../tidepool.md) |
| Upload to Nocturne | **Nocturne** | [Nocturne](../nocturne.md) |
| Send Libre 2 and Libre 3 readings to your LibreView account, for your LibreLinkUp followers (unofficial) | **LibreView** | [LibreView upload](../libreview-upload.md) |

## JSON address follower

Follows any server or home-made device that answers a web address with glucose readings.

1. In **Settings → Data Source** choose **I follow someone**, then **JSON Address** as the service.
2. Open **Status** below it, then **Web Address**, and type the address. **Check Now** asks it once
   without saving.
3. Choose **Answer Format** and **Check Every** (30 s to 5 min). Optional **Headers**, one per line,
   for example `Authorization: Bearer …`.

The app sends a GET request and takes the readings of the last 24 hours. The address and headers are
kept in the Keychain and are not part of backups. A server on the internet needs https; plain http
works only for devices in your local network. To be read in the background the app needs background
keep-alive (it is switched from Disabled to Normal when you choose this source; with Heartbeat, the
address is asked when the heartbeat arrives).

**JSON** answers: one reading, a list, or an object with `readings` or `entries`. A reading has
`timestamp` (or `date`, `mills`, `datetime`) and `glucose_mgdl` (or `sgv`, `mgdl`) or
`glucose_mmol` (or `mmol`). The body of this app's own [Outbound API](../outbound-api.md) JSON
webhook is one such reading, so a server that keeps the last one can be followed.

**GlucoWatch Text** answers: lines such as `TS:<time>|GV:5.6` (`GV` is mmol/L, `MGDL:` is mg/dL),
alone or inside the `message`, `text` or `body` fields of a JSON answer.

If the answer also carries the sender's insulin on board (`iob`, and optionally `cob`, with its own
`timestamp`), and this phone has no treatments of its own, the **Home** capsules show it with an antenna icon
while it is under 15 minutes old. Other entries in an answer are not imported.

Never tried with a real server or device.

## The Home screen on iPhone

From top to bottom:

- **Sensor.** The name and how long the sensor still lasts. The dot is the sensor noise, or the connection when you follow
  someone. A tap opens **Sensor**, a long press the calibration. On the sensor's last day it is orange and counts the hours.
- **Alarms.** Names the snoozed alarm and when it works again, or how many are silent; orange while any are. A tap opens the
  snooze screen.
- **Calendar** goes to a date on the chart and **+** logs a treatment in the
  [entry panel](../experimental-features.md#entry-panel). A long press on **+** offers the type of your last entry and all the
  others, with no amount filled in. Both can be hidden in **Settings → Experimental features → Chart and Home**.
- **…** has the rest: glucose readings, sensor, calibration, glucose adjustment, the original readings for ten seconds,
  quick show/hide, the night screen and keeping the screen on. A red lock in its place means the screen is kept on.
- **Glucose** with its arrow, the range in words, the change, the age and where the drawn forecast ends. While the chart is
  scrolled back, the value is crossed out and its date shows instead.
- **Chart.** The green band is the range between your low and high limits, and only your own limits are on the axis. The
  highest and lowest values stand beside the line, the end of the forecast at its end, and "new sensor" and "noise" where
  they apply.
- **Overview.** The frame is the part the main chart shows; drag it to move.
- **Statistics.** Tap the period to change it. The bar is the time below, in and above range. "Little data" means the
  readings cover less than 70 % of the period or under 3 hours; GMI shows from 16 hours of readings. A double tap changes the range.

Under the statistics one more line appears when it has something to say: no data source, a followed person's
connection, an offset, vehicle mode, Dexcom's mode or the watch.

With a pump panel the glucose row stays as it was. The iPad and the night screen have their own layouts.

## IOB and COB on Home

Insulin and carbs still on board are two small capsules on the main chart, left of a thin line at "now" (the newest
reading, or the present time when the reading is over 10 minutes old): a blue drop for insulin and an orange triangle
for carbs. The dots on the line sit on the insulin and carb curves. They replace the IOB and COB panel above the chart.

- With **Show insulin activity on the chart** on (**Settings → Experimental features → Treatments and devices →
  Insulins**), the blue number is the insulin left on its own curves (rapid insulins). The blue area on the chart shows how fast the
  insulin acts, so its height is not this number. A tap lists every insulin with eIOB and the basal insulin.
  The Apple Watch, Live Activity, glucose notification, Outbound API and the landscape chart show the same number.
- Otherwise it is xDrip's IOB estimate, and a tap shows how it was worked out. A pump or AID system's numbers open its
  status, which also keeps its row above the chart.
- The capsules move up to keep readings, treatments and the forecast visible. Scrolled back, they show the values of
  that moment, dimmed. The chart cursor hides them while it shows its own card.
- With **Therapy Summary** off (**Settings → General → Home Screen**), only the insulin-curve capsule shows.

## The day chart in landscape

Turn the phone on its side on Home to compare a day with your typical one.

- **Top row:** the day with arrows, the days that make the typical day (off, 3, 7, 14, 30, 60 or 90), the share in range,
  the average and the zones. A tap on the zones switches between TIR and TITR.
- **Chart:** the day's glucose over the typical day: its median, the band of half of your days and the band of almost all.
  Today's newest reading has its number beside it.
- **Below the glucose,** on the same hours: insulin and carbs on board, and the doses with their amounts. Of two doses close
  together only the larger has its number. Hiding treatments on the chart hides this part.
- With a pump or AID system the basal it delivered has its own chart on the right.
- A swipe or a tap on the left or right side of the chart still changes the day. A double tap on the date goes to today.

## Treatments

| Feature | Where | More |
| --- | --- | --- |
| Log a treatment in a short panel: the amount with a ruler, the time, food, and a button that names what it saves | **+** on Home (iPhone) or in **Treatments** | [Entry panel](../experimental-features.md#entry-panel) |
| Say or type "30 g carbs and 4 units insulin" | **Treatments** or the entry panel, microphone button | [Dictation](../treatment-dictation.md) |
| Log carbs or insulin by Siri, Shortcuts or the Action button | Shortcuts app: **Log carbs**, **Log insulin**, **Log treatment**. Insulin is read back and saved only after you confirm | [Dictation](../treatment-dictation.md) |
| Look up food and add up carbs | carbs entry, **Food** in the panel or **Food library** in the form | [Food library](../experimental-features.md#food-library) |
| See what a meal was made of | **Treatments** list, under the carbs entry; the entry's **Meal** section | [Food library](../experimental-features.md#food-library) |
| Add your own insulin with its action curve | **Settings → Experimental features → Treatments and devices → Insulins → Custom insulins** | [Custom insulins](../experimental-features.md#custom-insulins) |
| Estimate carbs from a photo | **Settings → Experimental features → Treatments and devices → Food photo** | [Food photo](../food-photo.md) |
| Usual amounts and step buttons | the entry panel (**Usual**) and the full form, no setting | [Amount assist](../experimental-features.md#amount-assist) |
| A dose under a new carb entry, and a warning about insulin food does not cover (arithmetic, not medical advice) | **Settings → Experimental features → Treatments and devices → Dose calculator** | [Dose calculator](../experimental-features.md#dose-calculator) |
| Undo a deleted treatment | **Treatments**, **Undo** within 5 seconds of deleting | |

## Meters, pens and Apple Health

**Devices → Pens and meters** shows every NovoPen with its last dose and a button that reads it, and every meter with its last value.
The rest is under **Settings → Experimental features → Treatments and devices**.

| Feature | Where | More |
| --- | --- | --- |
| Read insulin pens by NFC, or InPen and Pendiq over Bluetooth | **Insulin pens** | [NFC pens](../experimental-features.md#insulin-pens-nfc), [Bluetooth pens](../ble-pens.md) |
| Bluetooth glucose meters | **Glucose meters (Bluetooth)** | [Meters](../experimental-features.md#glucose-meters-bluetooth) |
| Use a meter reading as a calibration | **Glucose meters (Bluetooth) → Calibrate from meter readings** | [Meter calibration](../meter-calibration.md) |
| Offer a calibration for a check entered in the journal | **Calibrate from journal checks** (off) | [Calibration from the journal](../calibration-data.md#calibrating-from-the-journal) |
| GlucoMen Aero 2K meter by NFC | **GlucoMen (NFC)** | [GlucoMen](../glucomen.md) |
| Workouts, steps and heart rate from Apple Health | **Apple Health activity** | [Apple Health activity](../experimental-features.md#apple-health-activity) |
| Blood pressure from Apple Health in the Treatments list and on the chart | **Apple Health activity → Blood pressure in list and chart** | [Apple Health activity](../experimental-features.md#apple-health-activity) |
| Resting heart rate from Apple Health in Statistics | **Apple Health activity → Resting heart rate in Statistics** | [Apple Health activity](../experimental-features.md#apple-health-activity) |
| Body weight for insulin curves from Apple Health (matters for Fiasp and Levemir) | **Settings → Experimental features → Glucose prediction → Learning, body weight, times of day → Weight from Apple Health** | [Glucose prediction](../experimental-features.md#glucose-prediction) |

## Chart, trend and prediction

Under **Settings → Experimental features**. **Recommended set → Turn on** switches on the features
that only show or check more, without touching alarms or uploads.

**Glucose prediction** shows the forecast as it looks now, how far it reaches, how far off it has been on average, and your
own numbers. Learning, body weight, times of day, predicted alerts, dose hints and the upload have screens of their own below.

| Feature | Where | More |
| --- | --- | --- |
| Line instead of dots, chart cursor, lowest and highest values on the chart, likely range, sensor day counter | **Chart and Home** | [Experimental features](../experimental-features.md) |
| Smoother trend arrow | **Trend** | [Trend engine](../experimental-features.md#trend-engine) |
| Workouts, sensor starts and infusion site changes marked on the chart | **Chart and Home** | [Chart marks](../experimental-features.md#workout-sensor-start-and-site-change-marks) |
| Own glucose colours (also a colour-blind palette) and dot size | **Chart and Home → Colours and dot size** | [Colours](../experimental-features.md#glucose-colours-and-dot-size) |
| Go to a date from the Home chart (calendar button) | **Chart and Home** | [Jump to a date](../experimental-features.md#jump-to-a-date) |
| Log a treatment from the Home chart (**+** button) | **Chart and Home** | [Quick log](../experimental-features.md#quick-log-button) |
| Glucose prediction and dose hints | **Glucose prediction** | [Prediction](../experimental-features.md#glucose-prediction) |
| PIN lock for Devices and Settings | **Restricted mode** | [Restricted mode](../experimental-features.md#restricted-mode) |
| Fewer updates to save battery | **Power saving** | [Power saving](../experimental-features.md#power-saving) |

## Sensors

| Feature | Where | More |
| --- | --- | --- |
| Connect the next sensor early and switch without a gap (not Libre or Dexcom) | **Devices**, **+** while a sensor is connected | [Next sensor](../next-sensor.md) |
| How noisy the sensor is, and since when | **Home**, sensor button, the noise row | [Sensors](sensors.md) |
| Bluetooth signal, readings that did not arrive and the battery on one page | **Devices**, the sensor, **Connection** | [Sensors](sensors.md) |
| Record where each sensor was worn | **Home**, sensor button, **Sensor site** | [Sensor site log](../sensor-site-log.md) |
| Earlier sensors: how long each lasted, accuracy, wear site | **Home**, sensor button, **Sensor history** | [Sensor history](../sensor-history.md) |
| Delete wrong calibrations | **Home**, sensor button, **Calibration** | [Sensors](sensors.md#calibration) |
| See how the calibrations fit, switch one off or change it | **Home**, sensor button, **Calibration** | [Calibration data](../calibration-data.md) |
| Start a new Libre sensor without the Libre app (cannot be undone) | **Devices**, the Libre 2, MiaoMiao or Bubble screen, **Activate a new sensor** | [Libre activation](../libre-activation.md) |
| Libre 2 sensor status and last link problem | **Devices**, the Libre 2 screen | [Libre 2](../libre2-connection-and-status.md) |
| Restart a Dexcom G6 session before it ends (off-label) | **Devices**, the G6 transmitter, **Session restart** | [G6 restart](../dexcom-g6-session-restart.md) |

## Moving from Android

Under **Settings → Data Management → Import Data**.

| Feature | Where | More |
| --- | --- | --- |
| Bring readings and treatments from Glucy, Juggluco or a CSV file | **Glucy, Juggluco or CSV file** | [History import](../history-import.md) |

## Lists by day

**Treatments** and **Glucose readings** show one day at a time; the arrows or a tap on the date go to another one.

- **Treatments** has the day's glucose with the entries on it, what was taken in each part of the day, and carbs and the bolus
  given within 20 minutes of them as one meal. The filters are under the title, the rest is in **…**.
- **Glucose readings** has the day's curve (drag along it to read a value), the readings by the hour with their lowest and
  highest, and the filters **Out of range** and **Backfilled**. **Select** marks readings to delete.
  A tap on a reading shows what the app did with it: the sensor's own value, calibration, adjustment and smoothing, each with
  its change.

## Glucose adjustment

**Home → … → glucose adjustment**. Two numbers say what the sensor gives and what xDrip will show; on the chart the dashed line is
before, the coloured one after. **Offset** and **Curve** have a switch each, smoothing is chosen right on the screen, and the
question marks explain the rest. Limits and the consent before switching on are unchanged.

## When readings are missing

Under **Settings → About xDrip4iO5 and Help**.

| Feature | Where | More |
| --- | --- | --- |
| The last day in a few lines: readings folded together, failures with how long they lasted, alarms; by topic | **What happened** | [What happened](../app-exit-diagnostics.md#what-happened) |
| Every event line by line, with search and copy | **What happened → The full log** | |
| How the app ended when nobody closed it (phone restart, update, stopped by iOS), and iOS's own counts of exits and freezes | **What happened → The full log** | [Why the app stopped](../app-exit-diagnostics.md) |

## Apple Watch

| Feature | Where | More |
| --- | --- | --- |
| Log carbs or insulin | watch app, **+** on the main page, or one swipe above it | [Apple Watch](../apple-watch.md#log-carbs-and-insulin) |
| Delete an entry made on the watch | watch app, one swipe above the main page | [Apple Watch](../apple-watch.md#log-carbs-and-insulin) |
| Treatment marks on the watch chart | follows **Settings → General → Home Screen → Therapy** on the iPhone | [Chart marks](../apple-watch.md#chart-marks) |
| Snooze alarms | watch app, the same page, **Alarms** | [Snooze](../apple-watch.md#snooze-alarms) |
| Sensor status and the last 48 readings | watch app, one page after the large number | [Readings](../apple-watch.md#readings-and-sensor) |
| Fingerstick calibration | that page, **Calibrate** | [Calibrate](../apple-watch.md#calibrate) |

## Statistics and widgets

| Feature | Where | More |
| --- | --- | --- |
| Time in ranges by time of day, skin temperature (Sibionics, AiDex, iCan, Anytime, Ottai) | **Statistics** | |
| Low and high episodes of 15 minutes or more: a map of the last 14 days (a row is a day, a bar an episode), how many, how long and when most start, and the list with filters and the meal before a high; the days of the week side by side | **Statistics**, **Show all** for the list | |
| One day: time in range, the curve with food and doses under it, its episodes and totals; arrows or a swipe for the next day | **Statistics → Day by day**, a day; or an episode in the list | |
| Conclusions in words (**Insights**): gaps in the data, very lows, long highs, a part of the day that stands out, high nights, the change on the period before, uneven days, variability, and recurring lows, very highs and rises after meals | **Statistics → Insights** | |
| Choose which cards show and in what order | **Statistics → … → Arrange cards** | |
| Today, a fixed period or your own dates; under each range percentage, how many hours a day that is | **Statistics**, the buttons above the cards | |
| A calendar of days coloured by time in range; tap a day to see its chart | **Statistics → Day by day** | |
| Sensor accuracy against fingersticks | **Statistics** | [Sensor accuracy](../sensor-accuracy.md) |
| GRI, MAGE, MODD and other metrics, comparison with the period before | **Statistics** | [Advanced metrics](../advanced-glucose-metrics.md) |
| A widget with the state in words, a three-hour graph, time in range and average over 24 hours and insulin on board | add **Adaptive Status** from the widget gallery | [Adaptive Status](../adaptive-status-widget.md) |
| A PDF report; choose its pages: the last 7 days, daily summary and trends, patterns and episodes, a chart of every day (the latest 90), data tables (by hour, past each limit, day by day), closed loop data. The report covers whole days up to yesterday. The setup screen shows the pages in small with their number; the finished report can be shared, printed and given a password | **Statistics**, the report icon at the top | |
| A short report of one page for yourself | **Statistics**, the report icon at the top **→ For me** | |
| Export readings (with raw and calibrated values), calibrations and treatments as CSV files | **Statistics**, the report icon at the top **→ CSV** | [Export to CSV](../csv-export.md) |
| Control Center, Lock Screen and Action button controls (iOS 18 or later): log carbs, snooze all, quiet window, speak readings | **Control Center → Add a Control** | [Control Center](../control-center.md) |
