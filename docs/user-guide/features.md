# Features and where to find them

Features this fork adds on top of xDrip4iOS. Everything that sends data elsewhere is off until you
set it up, except where noted. Many features have not been tried on real hardware or services; the
linked page says what is unverified.

## Alarms and reminders

Under **Settings → Alerts and Notifications**.

| Feature | Where | More |
| --- | --- | --- |
| Predicted low, predicted high and persistent high alarms | **Alarms** | [Experimental features](../experimental-features.md) |
| Check that alarms can reach you (permissions, sound, Bluetooth) | **Reliability check** | [Reliability check](../reliability-check.md) |
| Ring urgent low and missed readings through Silent mode (iOS 26 or later, off by default) | **Reliability check** | [Silent mode](../reliability-check.md#ring-through-silent-mode-alarmkit-ios-26-and-later) |
| Higher low alarms and spoken readings while driving | **Vehicle mode** | [Vehicle mode](../vehicle-mode.md) |
| Message someone when a glucose alarm is not answered (needs an Outbound API destination) | **Alarm escalation** | [Alarm escalation](../alarm-escalation.md) |
| Your own recurring reminders | **Reminders** | [Reminders](../custom-reminders.md) |
| A morning notification that sums up the night (off by default) | **Reminders → Morning summary of the night** | [Morning summary](../custom-reminders.md#morning-summary-of-the-night) |
| Smart alarms (fewer alarms while glucose is already turning back) and a quiet window (lows still sound) | **Settings → Experimental features → Alarms** | [Experimental features](../experimental-features.md#smart-alarms), [Quiet window](../experimental-features.md#quiet-window) |

## Sharing and services

Under **Settings → Sharing and Services**.

| Feature | Where | More |
| --- | --- | --- |
| Upload every reading instead of one in 5 minutes (**on by default** in this fork, also for Apple Health and Dexcom Share) | **Nightscout → Upload Options**, and the settings of each service | |
| Send stored history to Nightscout again | **Nightscout → Upload Options → Send History Again** | [Backfill](../nightscout-backfill.md) |
| Follower reads through Nightscout API v3 | **Nightscout → Use API v3** | [API v3](../nightscout-api-v3.md) |
| Telegram bot, JSON webhook, InfluxDB | **Outbound API** | [Outbound API](../outbound-api.md) |
| Upload to Tidepool | **Tidepool** | [Tidepool](../tidepool.md) |
| Upload to Nocturne | **Nocturne** | [Nocturne](../nocturne.md) |

## Treatments

| Feature | Where | More |
| --- | --- | --- |
| Say or type "30 g carbs and 4 units insulin" | **Treatments**, microphone button | [Dictation](../treatment-dictation.md) |
| Log carbs or insulin by Siri, Shortcuts or the Action button | Shortcuts app: **Log carbs**, **Log insulin**, **Log treatment** | [Dictation](../treatment-dictation.md) |
| Look up food and add up carbs | carbs entry, **Food library** | [Food library](../experimental-features.md#food-library) |
| Estimate carbs from a photo | **Settings → Experimental features → Treatments and devices → Food photo** | [Food photo](../food-photo.md) |
| Usual amounts and step buttons | the treatment editor, no setting | [Amount assist](../experimental-features.md#amount-assist) |

## Meters, pens and Apple Health

Under **Settings → Experimental features → Treatments and devices**.

| Feature | Where | More |
| --- | --- | --- |
| Read insulin pens by NFC, or InPen and Pendiq over Bluetooth | **Insulin pens** | [NFC pens](../experimental-features.md#insulin-pens-nfc), [Bluetooth pens](../ble-pens.md) |
| Bluetooth glucose meters | **Glucose meters (Bluetooth)** | [Meters](../experimental-features.md#glucose-meters-bluetooth) |
| Use a meter reading as a calibration | **Glucose meters (Bluetooth) → Calibrate from meter readings** | [Meter calibration](../meter-calibration.md) |
| GlucoMen Aero 2K meter by NFC | **GlucoMen (NFC)** | [GlucoMen](../glucomen.md) |
| Workouts, steps and heart rate from Apple Health | **Apple Health activity** | [Apple Health activity](../experimental-features.md#apple-health-activity) |

## Chart, trend and prediction

Under **Settings → Experimental features**. **Recommended set → Turn on** switches on the features
that only show or check more, without touching alarms or uploads.

| Feature | Where | More |
| --- | --- | --- |
| Line instead of dots, chart cursor, likely range, sensor day counter | **Chart and Home** | [Experimental features](../experimental-features.md) |
| Smoother trend arrow for Sibionics | **Trend (Sibionics)** | [Trend engine](../experimental-features.md#trend-engine-sibionics) |
| Glucose prediction, insulin curves and dose hints | **Glucose prediction** | [Prediction](../experimental-features.md#glucose-prediction) |
| PIN lock for Devices and Settings | **Restricted mode** | [Restricted mode](../experimental-features.md#restricted-mode) |
| Fewer updates to save battery | **Power saving** | [Power saving](../experimental-features.md#power-saving) |

## Sensors

| Feature | Where | More |
| --- | --- | --- |
| Record where each sensor was worn | **Home**, sensor button, **Sensor site** | [Sensor site log](../sensor-site-log.md) |
| Earlier sensors: how long each lasted, accuracy, wear site | **Home**, sensor button, **Sensor history** | [Sensor history](../sensor-history.md) |
| Delete wrong calibrations | **Home**, sensor button, **Calibration History** | [Sensors](sensors.md#calibration) |
| Start a new Libre sensor without the Libre app (cannot be undone) | **Devices**, the Libre 2, MiaoMiao or Bubble screen, **Activate a new sensor** | [Libre activation](../libre-activation.md) |
| Libre 2 sensor status and last link problem | **Devices**, the Libre 2 screen | [Libre 2](../libre2-connection-and-status.md) |
| Restart a Dexcom G6 session before it ends (off-label) | **Devices**, the G6 transmitter, **Session restart** | [G6 restart](../dexcom-g6-session-restart.md) |

## Statistics and widgets

| Feature | Where | More |
| --- | --- | --- |
| Time in ranges by time of day, Sibionics skin temperature | **Statistics → Summary** | |
| Low and high episodes of 15 minutes or more (how many, how long, when most start, and the list), and the days of the week side by side | **Statistics → Summary** | |
| Conclusions in words (**Insights**): gaps in the data, very lows, long highs, a part of the day that stands out, high nights, the change on the period before, uneven days, variability, and recurring lows, very highs and rises after meals | **Statistics → Summary → Insights** | |
| Choose which cards show and in what order | **Statistics → Arrange cards**, under the last card | |
| Today, a fixed period or your own dates; under each range percentage, how many hours a day that is | **Statistics**, the buttons above the cards | |
| A calendar of days coloured by time in range; tap a day to see its chart | **Statistics → Trends → Day by day** | |
| Sensor accuracy against fingersticks | **Statistics → Summary** | [Sensor accuracy](../sensor-accuracy.md) |
| GRI, MAGE, MODD and other metrics, comparison with the period before | **Statistics → Summary** | [Advanced metrics](../advanced-glucose-metrics.md) |
| A widget that changes with the glucose status | add **Adaptive Status** from the widget gallery | [Adaptive Status](../adaptive-status-widget.md) |
| A PDF report; choose its pages: the last 7 days, daily summary and trends, patterns and episodes, a chart of every day (the latest 90), data tables (by hour, past each limit, day by day), closed loop data | **Statistics → Generate Report → Sections** | |
| Export readings (with raw and calibrated values), calibrations and treatments as CSV files | **Statistics → Generate Report → Export to CSV** | [Export to CSV](../csv-export.md) |
