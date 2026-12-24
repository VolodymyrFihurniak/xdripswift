# Sensor site log

Sensor management → Sensor site. Where on the body each sensor was worn: upper arm, thigh, belly, lower back, buttocks or other (your own words).
Port of xDrip+ `NewSensorLocation` / `Sensor.sensor_location`; **uncompiled**.

- The choice belongs to the sensor's start date, so it follows the sensor, not the transmitter. Change it or clear it at any time.
- The screen lists the ten sensors before the current one, newest first, so you can see what you used before.
- A past sensor's site can be set from **Sensor history** (`docs/sensor-history.md`).
- It only records. It never suggests where the next sensor should go: that is medical advice the app cannot give.
- Kept on the phone only (`sensorSiteLog` in UserDefaults, the newest 30 sensors, included in backups). Nothing is uploaded, not even to Nightscout.

xDrip+ also offers "I don't wish to share" because its location is uploaded with the sensor; a log that stays on the phone needs no such option, clearing the entry means the same.
Code: `xDrip/SwiftUIViews/Sensor/SensorSiteLog.swift`, the row in `SensorManagementView`.
