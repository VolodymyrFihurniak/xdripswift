# Dexcom G6: restart the session ahead of its end

An optional, **off-label** feature of the Dexcom G6 device screen. When the session of the sensor is
older than 9 days, xDrip4iOS stops it and starts it again with a start time in the past ("time
travel"), so the sensor goes on without the 2 hour warm-up gap and without waiting for the 10 days to
end. It is a port of xDrip+'s "Preemptive restarts" (`Ob1G5StateMachine.restartSensorWithTimeTravel`).

**Status:** written without a Swift compiler and never tried on a transmitter. The CI is the first
compiler. The pure parts (frame bytes, session age, the order of the two commands, the confirmation
of the new session) have unit tests (`DexcomG6PreemptiveRestartTests`) whose numbers come from
`tools/dexcom_g6_restart_reference.py`.

## Warning

Dexcom does not support a session start in the past. What happens depends on the transmitter
firmware: it can refuse the start, which leaves the sensor stopped until you start it again, and
readings after a restart can be off and may need calibration (the restart has no sensor code, so
the transmitter asks for calibration like after a start with code `0000`). A restart does not make the
sensor itself last longer than it is made for. The switch asks for a confirmation that says so, and it
is off for every transmitter until you turn it on.

## Where

Bluetooth → the Dexcom G6 transmitter → **Session restart**. Only for a G6 (transmitter id not
starting with 4, firmware read from the transmitter). Not in co-existence mode (the commands must be
sent by this app).

- **Restart session ahead of its end**: the switch (confirmation when turning it on). It can only be
  turned on when the firmware is one that xDrip+ knows to accept the restart.
- **Extended time travel**: only for firmware 1.6.5.25, the one xDrip+ lists as tested. The start is
  put 3 days and 2 hours back (instead of 1 h 50 min), so the new session does not look young.
- **Last restart**: when the latest restart was requested.
- **Maximum Sensor Days**: the sensor now outlives 10 days, so the same number as the Anubis override
  applies (a visual reminder only, `maxSensorAgeInDays()` of the transmitter).

## How it works

`CGMG5Transmitter.processTransmitterTimeRxMessage` (the transmitter time arrives every connection
cycle, at most every 30 minutes) asks `DexcomG6PreemptiveRestart.isDue`: session older than 9 days and
younger than 30. The restart is requested only when the setting is on, the firmware is in
`capableFirmwareVersions` (xDrip+ `KNOWN_G6_FIRMWARES` plus the rev 2 raw firmware 2.18.2.67), the
session is the one of the active xDrip4iOS sensor, nothing is pending and the last request is at least
6 hours old (the last two conditions are not in xDrip+: they stop a transmitter that ignores the
commands from being asked at every connection).

The request is one `DexcomG6PreemptiveRestartRecord` in UserDefaults. `fireflyMessageFlow` sends its
commands one at a time, the next one only after the transmitter answered:

1. stop, at the requested start time (now less 1 h 50 min, or less 3 d 2 h extended);
2. start, no sensor code (11 bytes), start time as above, transmitter clock value of one second
   later. xDrip+ sends the start behind the stop whatever the stop answered (a stop without a session
   answers "no session in progress"), and so does this port;
3. an accepted start (`manualCalibrationSessionStarted`) makes the flow read the transmitter time at
   once. A refused start is sent once more at the present time (a plain restart with its warm-up) and
   then given up with a notification. A lost link sends again what was not answered (at most 3 start
   commands), and reads the transmitter time first, because the start may have gone through.

The answer to the start is **not** a user's sensor start: it does not reach
`sensorSessionStartResultReceived`. While the stop is in effect and the start unanswered, a "session
stopped" status is not reported as a stopped sensor (`sensorStopDetected` would stop the xDrip4iOS
sensor).

**The restart is not a new sensor.** The new session has a new start counter. The transmitter time
that reports it (within 2 minutes of the clock value that was sent) is bound to the running
xDrip4iOS sensor with a `DexcomSensorSessionIdentity` (`DexcomG6PreemptiveRestartRecord.rebinding`),
so `newSensorDetected` is not called and calibrations, sensor age and Nightscout sensor events stay.
If the transmitter reports something else, nothing is bound and the session is handled like any
session the transmitter reports (a new sensor, as when the user restarts it by hand).

A notification tells the user at the request (xDrip+ `ob1SessionRestartRequested`) and when the restart
failed. Deleting the user's sensor, starting a new one in the app or stopping it drops a pending
request; switching the setting off does not, so a half-done restart still finishes (otherwise the
sensor would be left stopped).

Nothing here is saved in backups (`BackupService.isPortableSetting`), and deleting the transmitter
clears its setting.

## Differences from xDrip+

- G6 only (the 9 day threshold; xDrip+ also restarts a G5 after 6 days).
- A transmitter whose firmware was not read is not restarted (xDrip+ treats an unknown firmware as capable).
- The restart spacing, the expiry (3 hours), the retry at the present time and the bound on start
  commands are additions.
- The new session is bound to the xDrip4iOS sensor (xDrip+ keeps its own sensor object, too).
- No separate "Alert on preemptive restart" switch: the notification is always posted.
- xDrip+ also writes a "Sensor session was restarted" note to the timeline; not done here.

## Unverified

Nothing was tried on a transmitter: whether the firmware takes the start in the past, what the
transmitter answers to the stop and start, whether the new session start counter matches the clock
value sent (and within 2 minutes), the status the transmitter reports right after the restart
(warm-up for 10 minutes, then needs calibration) and how Home shows it, and the behaviour when the
app is in the background while the commands are in flight.
