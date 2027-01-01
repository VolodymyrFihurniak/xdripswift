# Sensors this fork adds

For Dexcom, Libre and transmitters such as MiaoMiao or Bubble, use the
[upstream documentation](https://xdrip4ios.readthedocs.io/en/latest/connect/cgm/).

| Sensor | Name in the app | Reading every |
| --- | --- | --- |
| [Sibionics 1, 2, GS3](#sibionics) | Sibionics 1, Sibionics 2, Sibionics GS3 | 1 min |
| [Sibionics GS3 sold in China](#sibionics-gs3-china) | Sibionics GS3 China | 1 min |
| [Sibionics GS1 Pro](#sibionics-gs1-pro) | Sibionics GS1 Pro | 1 min |
| [Sinocare iCan i3, i6](#ican) | iCan | 1 or 3 min |
| [AiDex X, LinX](#aidex) | AiDex | 1 min |
| [Anytime (Yuwell)](#anytime) | Anytime | 3 min |
| [MQ / Glutec](#mq) | MQ | 3 min |
| [Ottai, Syai](#ottai) | Ottai | 1 min |
| [CareSens Air](#caresens-air) | CareSensAir | 5 min |
| [Accu-Chek SmartGuide](#smartguide) | SmartGuide | 5 min |

Sibionics 1, 2 and GS3 are this fork's main target. **All the other sensors above have never been tried
on a real sensor:** their drivers build and pass their tests, but nobody has confirmed that they work. Check
every value against a meter.

## Add a sensor

1. In **Settings → Data Source** choose **Master**.
2. Close the manufacturer's app. A sensor talks to one phone at a time.
3. Open **Devices**, tap **+** and choose the sensor: types you have worn are on top, the others are under their brand, and the search takes the name on the box.
4. Read the notice if one appears, then tap **Scan**.
5. Tap your sensor in the list of nearby sensors. With several in range, hold the phone close to
   yours and pick the strongest signal.

Keep the app open while it scans and connects for the first time. Only one CGM is in use: to change to
another one, disconnect or delete the current one, or add the new one as the
[next sensor](#next-sensor).

## Calibration

Sibionics has its own [calibration methods](../sibionics2-troubleshooting.md#calibration-methods).

For iCan, AiDex, Anytime, Ottai, CareSens Air, Sibionics GS3 China and Sibionics GS1 Pro a fingerstick entered with the calibration button
shifts the sensor's value inside the app; nothing is written to the sensor, unless an AiDex sensor is set to
[calibrate in the sensor](#aidex) or an Anytime CT5 has **Calibrate in the transmitter** on. MQ and SmartGuide are
different, see their sections.

To calibrate, press and hold the sensor button at the top of **Home**. To remove a calibration, tap
the sensor button, open the **Calibration** row and swipe the calibration away
(all Sibionics sensors, iCan, AiDex, Anytime, Ottai and CareSens Air). The same screen shows how the calibrations fit
and lets you switch one off or change it instead: [Calibrations](../calibration-data.md).

The calibration screen says whether it is a good time. When it is better to wait, **Remind later** sends one notification.

## Next sensor

Put the new sensor on before the current one ends and add it while the current one stays connected. It
waits next to it: no alarms, no uploads, nothing on the chart. On its screen, tap **Switch to this
sensor now** or turn on **Switch when the current one ends**. At the switch its readings fill the time
after the current sensor's last one, so there is no gap.

Sibionics, iCan, AiDex, Anytime, MQ, Ottai, CareSens Air and SmartGuide can wait like this. **Never
tried with two real sensors.** Details: [Next sensor](../next-sensor.md).

## When there are no readings

- Open the sensor under **Devices**. After 11 minutes without a reading the card at the top turns red and says what to try.
  **Connect again** asks for the connection once more; the sensor and its settings stay as they are. For Sibionics, **Log**
  opens the connection log.
- Check that Bluetooth is on and the manufacturer's app is closed.
- **Settings → About xDrip4iO5 and Help → What happened** shows the last day, and **The full log** every event, per sensor. Include it when you
  report a problem.

## Sibionics

Full guide: [Sibionics troubleshooting](../sibionics2-troubleshooting.md).

The sensor's screen under **Devices** has its settings in groups: **Algorithm** (**Glucose model**, calibration method),
**Code and sensitivity** (QR code, label, factory sensitivity), **Sensor data**, **Connection log** and **Sensor reset**.
**Disconnect** and **Delete** are at the end.

- **Sibionics 2:** type the 14-character code from the sensor's QR label into **Sensor QR code**, or
  use **Scan sensor label**. The code sets the factory sensitivity.
- **Sibionics 1:** European and Chinese sensors are told apart automatically. Scanning the package
  label under **Factory sensitivity** is optional.
- **GS3 (international, including the US):** choose **Sibionics GS3** in the list. It is added as a
  Sibionics 1 with **GS3 sensor** turned on. The GS3 sold in China is a different sensor, see
  [Sibionics GS3 China](#sibionics-gs3-china).
- There is no warm-up wait. Sensor life is extended automatically: Sibionics 1 to 23 days 19 hours,
  GS3 to 15 days 12 hours.
- **Sibionics 2** runs up to 23 days with sensor resets. Four hours before day 23 the app resets the
  sensor even when **Automatic sensor reset** is off.
- **Glucose model** chooses between the manufacturer's algorithm (**Stock**, the default) and four
  experimental ones. Changing it recalculates the history.

## Sibionics GS3 China

For the GS3 sold in mainland China only. **Never tried on a real sensor**, and part of its protocol
has not been confirmed on one.

- A sensor that was never started is started when this app connects to it. That cannot be undone.
- Glucose is the value the sensor itself reports, so it needs no code from the label.
- A fingerstick entered with the calibration button shifts the value inside the app.
- The app counts 15.5 days; 14 days is shown as **Rated end**.

Details: [Sibionics GS3 China](../sibionics-gs3-china.md).

## Sibionics GS1 Pro

For the GS1 Pro sold in mainland China only. **Never tried on a real sensor.**

- Close the manufacturer's app first.
- A sensor that was already started is read at once.
- A new sensor is started only after you scan its package label (**Package label** on the sensor screen).
  Starting a sensor cannot be undone.
- Glucose is the value the sensor itself reports.
- The app counts 14 days, shown as **Rated end**.

Details: [Sibionics GS1 Pro](../sibionics-gs1-pro.md).

## iCan

- **Start the sensor with the manufacturer's app first.** This app cannot start one.
- Missed readings are fetched afterwards: the last 24 hours first, then the rest of the session.
- When the sensor sends its skin temperature, **Statistics** shows it.
- The app counts 28 days; the model's rated life is shown separately as **Rated end**.

Details: [iCan](../ican.md).

## AiDex

- A sensor that has not been started yet is started by this app.
- If iOS asks to pair, accept.
- Sensors advertised as `AiDEX F-…` cannot be used: they need a key from the manufacturer's online
  service.
- A missed stretch is fetched afterwards, from anywhere in the sensor's session.
- **Calibrate in the sensor** (sensor screen under **Devices**, off by default) writes each fingerstick into the sensor
  instead. It cannot be taken back, and the switch stays on until a new session.
- **Reset sensor** (same screen, older firmware only) erases the sensor and starts a new session.

Details: [AiDex](../aidex.md).

## Anytime

- Supported families: CT2, CT4 and CT5. CT2.5 and every CT3 model are refused.
- Readings start after a warm-up of 40 to 180 minutes, depending on the family.
- CT4: scan or type the code on the sensor box under **Sensor code (CT4)**, on the add screen before
  you pick the transmitter or later on its device screen. Without it xDrip uses a standard factory
  slope, so values can be less accurate. Enter the new code with each new sensor.
- **Estimate from current after rated life** (CT5, off by default) keeps showing an estimate after the
  sensor has stopped computing glucose. These look like normal readings. Do not dose on them.
- **Calibrate in the transmitter** (CT5, on its device screen, off by default): a fingerstick is written into
  the transmitter and cannot be taken back. xDrip applies no calibration of its own while it is on. It is
  accepted only 24 hours after the session starts and while glucose is stable.
- **Restart sensor** (CT5, same place) ends the transmitter's session and starts a new one. Readings you
  already have stay in the app. Neither action has been tried on a real sensor.

Details: [Anytime](../anytime.md).

## MQ

The transmitter sends an electrical current, not glucose, and this app does not use the
manufacturer's online service that supplies the sensor's sensitivity. **No value appears until you do
one of these:**

- Calibrate with a fingerstick (works after about 25 minutes of packets; 40 to 400 mg/dL).
- Or enter **Sensitivity** under **Algorithm inputs** and choose the **Sensitivity scale**. Values
  appear after about an hour. A wrong scale gives values about ten times too high or low.

Accuracy has never been compared with a reference. Details: [MQ](../mq.md).

## Ottai

- A sensor activated with the manufacturer's app works as it is. A **new** sensor can instead be activated
  from its device screen (**Activate the new sensor**); this cannot be undone and has not been tried on a
  real sensor.
- If a new sensor does not show up, try **Wake the sensor with NFC** (in the **Sensor material** section)
  before you scan.
- **You need the sensor material:** the keys and coefficients of your sensor, in the JSON format that
  JugglucoNG exports. Copy it, then use **Import from clipboard** in the **Sensor material** section
  before you scan. This app cannot obtain it for you.
- The material stays in the phone's Keychain and is not in backups.
- The first 10 minutes after activation are not shown.

Details: [Ottai](../ottai.md).

## CareSens Air

- Have the 6-character PIN from the sensor box. iOS asks for it in its own pairing dialog.
- The transmitter connects briefly every 5 minutes, so waiting a few minutes is normal.
- A transmitter with firmware 1.5 or later that belongs to another app refuses this phone. The device
  screen says so.
- Glucose is calculated in this app and can differ from the manufacturer's app.
- If pairing keeps failing, forget the device in the iOS **Settings → Bluetooth** and add it again.

Details: [CareSens Air](../caresens-air.md).

## SmartGuide

- Have the 6-digit PIN of the sensor. iOS asks for it in its own pairing dialog.
- The list shows every nearby device with the standard Bluetooth glucose service, so check the name.
- A fingerstick you enter is **written to the sensor itself** (40 to 400 mg/dL, at most an hour old).
  The sensor decides what to do with it.
- Readings missed while disconnected are asked for afterwards, up to 8 hours back.
- **Write the session start time to the sensor** changes data in the sensor. Leave it off unless you
  have a reason.

Details: [SmartGuide](../smartguide.md).
