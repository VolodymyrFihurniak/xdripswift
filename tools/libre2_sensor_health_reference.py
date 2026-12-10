#!/usr/bin/env python3
"""Reference for Libre2SensorHealthTests (xDrip Tests/Libre2FrameAssemblerTests.swift).

A plain Python port of `Libre2SensorHealth` (xDrip/BluetoothTransmitter/CGM/Libre/Utilities/Libre2BLEUtilities.swift), which follows
JugglucoNG's legacy sensor error rules (`SensorGlucoseData.setSensorError` / `hasSensorError` / `isScanNeeded` and the `libre2.cpp`
warm-up rule): an error episode starts at the first frame without a usable value, a pause of 10 minutes between two such frames starts a
new episode, the error is shown after 3 frames, "replace sensor?" after the episode lasted 10 minutes, a valid reading clears it, and
nothing is shown as an error while the last packet is older than 10 minutes ("no connection is the truthful state").
Run it and copy the printed sequences into the tests: `python3 tools/libre2_sensor_health_reference.py`.
"""

WARM_UP_MINUTES = 60
ERROR_FRAMES_NEEDED = 3
STALE_SECONDS = 600.0
REPLACE_AFTER_SECONDS = 600.0
UNDECRYPTABLE_FRAMES_NEEDED = 3


class Health:
    def __init__(self):
        self.error_frames = 0
        self.error_start = None
        self.last_error_frame_at = None
        self.replace_suggested = False
        self.undecryptable_frames = 0
        self.last_packet_at = None
        self.last_valid_at = None
        self.sensor_minutes = None

    def record(self, outcome, sensor_minutes, now):
        self.last_packet_at = now
        if sensor_minutes is not None:
            self.sensor_minutes = sensor_minutes
        if outcome == "valid":
            self.error_frames = 0
            self.error_start = None
            self.last_error_frame_at = None
            self.replace_suggested = False
            self.undecryptable_frames = 0
            self.last_valid_at = now
        elif outcome == "undecryptable":
            self.undecryptable_frames += 1
        else:
            self.undecryptable_frames = 0
            # warm-up gaps are not errors (libre2.cpp: nutime >= starttime + warmup)
            if sensor_minutes is not None and sensor_minutes < WARM_UP_MINUTES:
                return
            if self.last_error_frame_at is not None and now - self.last_error_frame_at >= STALE_SECONDS:
                self.error_start = None
            if self.error_start is None:
                self.error_start = now
                self.error_frames = 0
                self.replace_suggested = False
            self.error_frames += 1
            self.last_error_frame_at = now
            # decided when a frame arrives, like JugglucoNG's `replacesensor`, never while time merely passes
            if now - self.error_start >= REPLACE_AFTER_SECONDS:
                self.replace_suggested = True

    def status(self, now, max_sensor_minutes):
        if self.last_packet_at is None:
            return "unknown"
        if max_sensor_minutes is not None and self.sensor_minutes is not None and self.sensor_minutes >= max_sensor_minutes:
            return "ended"
        if now - self.last_packet_at >= STALE_SECONDS:
            return "noSignal"
        if self.undecryptable_frames >= UNDECRYPTABLE_FRAMES_NEEDED:
            return "scanSensor"
        if self.error_frames >= ERROR_FRAMES_NEEDED:
            return "replaceSensor" if self.replace_suggested else "sensorError"
        if self.sensor_minutes is not None and self.sensor_minutes < WARM_UP_MINUTES:
            return "warmingUp"
        return "ok" if self.last_valid_at is not None else "unknown"


T0 = 1_800_000_000.0
MAX = 20880  # 14.5 days, LibreSensorType.libre2


def run(name, steps, max_minutes=MAX):
    """steps: (seconds after T0, outcome, sensor minutes or None); a status is printed after each one."""
    health = Health()
    out = []
    for at, outcome, minutes in steps:
        health.record(outcome, minutes, T0 + at)
        out.append(health.status(T0 + at, max_minutes))
    print(name)
    print("  " + ", ".join(out))
    return health


def main():
    print("no frame yet:", Health().status(T0, MAX))

    run("warm-up gaps are not errors (age 5..9 min)",
        [(60 * i, "noCurrentValue", 5 + i) for i in range(5)])

    run("two error frames are not an error, the third is, a valid reading clears it",
        [(0, "valid", 3000), (60, "noCurrentValue", 3001), (120, "noCurrentValue", 3002), (180, "noCurrentValue", 3003),
         (240, "valid", 3004)])

    h = run("the episode lasts 10 minutes exactly at the 11th frame",
            [(60 * i, "noCurrentValue", 3000 + i) for i in range(12)])
    print("  episode start offset:", h.error_start - T0, "frames:", h.error_frames)

    run("a 700 s pause starts a new episode, so one frame afterwards is not an error",
        [(0, "valid", 3000), (60, "implausibleValue", 3001), (120, "implausibleValue", 3002),
         (180, "implausibleValue", 3003), (880, "implausibleValue", 3014)])

    run("repeated values count as error frames",
        [(0, "valid", 3000), (60, "repeatedValues", 3001), (120, "repeatedValues", 3002), (180, "repeatedValues", 3003)])

    run("three frames that cannot be decrypted ask for a scan, a decryptable frame clears it",
        [(0, "valid", 3000), (60, "undecryptable", None), (120, "undecryptable", None), (180, "undecryptable", None),
         (240, "valid", 3004)])

    run("a frame that decrypts but has no value resets the decrypt count",
        [(0, "valid", 3000), (60, "undecryptable", None), (120, "undecryptable", None), (180, "noCurrentValue", 3003),
         (240, "undecryptable", None), (300, "undecryptable", None)])

    run("no packets for 10 minutes hides an error: no signal",
        [(0, "valid", 3000), (60, "noCurrentValue", 3001), (120, "noCurrentValue", 3002), (180, "noCurrentValue", 3003)])
    h = Health()
    for at, outcome, minutes in [(0, "valid", 3000), (60, "noCurrentValue", 3001), (120, "noCurrentValue", 3002),
                                 (180, "noCurrentValue", 3003)]:
        h.record(outcome, minutes, T0 + at)
    print("  at +779 s:", h.status(T0 + 779, MAX), "| at +780 s:", h.status(T0 + 780, MAX), "| at +5000 s:", h.status(T0 + 5000, MAX))

    run("the sensor ends at its maximum age (one minute before it is still fine)",
        [(0, "valid", MAX - 1), (60, "valid", MAX), (120, "noCurrentValue", MAX + 1)])
    run("no maximum age known never ends the sensor", [(0, "valid", 99999)], max_minutes=None)

    run("valid frames in the warm-up window say warming up, then OK",
        [(0, "valid", 59), (60, "valid", 60)])

    run("errors only, never a valid reading: unknown until three error frames",
        [(0, "noCurrentValue", 3000), (60, "noCurrentValue", 3001)])


if __name__ == "__main__":
    main()
