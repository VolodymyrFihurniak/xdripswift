# Sensor site log

Sensor management → Sensor site. Where on the body each sensor was worn: upper arm, thigh, belly, lower back, buttocks or other (your own words).
Port of xDrip+ `NewSensorLocation` / `Sensor.sensor_location`; **uncompiled**.

- The place is picked on a body drawn from the front and from behind, with the left or right side. The side is the person's own, and "left" and "right" stand under each figure. "Other" has no side, and neither have entries made before the side was asked (`SensorSiteEntry.side` is optional).
- The dots show where the sensors of the last half year were worn. Under the figures, each site has its number of sensors, how long they worked on average and their MARD.
- The choice belongs to the sensor's start date, so it follows the sensor, not the transmitter. Change it or clear it at any time.
- A past sensor's site can be set from **Sensor history** (`docs/sensor-history.md`).
- It only records. It never suggests where the next sensor should go: that is medical advice the app cannot give.
- Kept on the phone only (`sensorSiteLog` in UserDefaults, the newest 30 sensors, included in backups). Nothing is uploaded, not even to Nightscout.

xDrip+ also offers "I don't wish to share" because its location is uploaded with the sensor; a log that stays on the phone needs no such option, clearing the entry means the same.
Code: `xDrip/SwiftUIViews/Sensor/SensorSiteLog.swift`, the row in `SensorManagementView`.
