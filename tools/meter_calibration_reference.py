#!/usr/bin/env python3
"""Reference for MeterCalibration.decide (xDrip/Managers/Therapy/ExperimentalTherapy.swift).

An independent port of the decision rules, written from the xDrip+ sources
(BluetoothGlucoseMeter.evaluateLastRecords, BloodTest.opportunisticCalibration, AddCalibration), used to
produce the expected values of MeterCalibrationTests. Run it to print the Swift table rows.

Times are seconds relative to the moment the meter measured (0). `now`, `latest` and `last` are offsets from it.
"""

INTERSTITIAL_LAG = 600
PAIRING_TOLERANCE = 300
MIN_INTERVAL_AFTER_CALIBRATION = 3600
FUTURE_TOLERANCE = 600
MAX_AGE = 12 * 3600
ASK_WINDOW = 20 * 60
VALUE_RANGE = (40.0, 400.0)


def decide(mode, mg_dl, now, latest, last, stable, quiet):
    """mode: 'off' | 'ask' | 'automatic'. latest/last: offsets or None. Candidate measured at 0."""
    if mode == 'off':
        return '.discard(.off)'
    age = now - 0
    if age < -FUTURE_TOLERANCE:
        return '.discard(.future)'
    if age > MAX_AGE:
        return '.discard(.tooOld)'
    if not (VALUE_RANGE[0] <= mg_dl <= VALUE_RANGE[1]):
        return '.discard(.valueOutOfRange)'
    measured = min(0, now)
    if last is not None and measured <= last:
        return '.discard(.notNewerThanCalibration)'
    if mode == 'ask':
        return '.discard(.tooLateForLatestReading)' if age > ASK_WINDOW else '.prompt'
    if last is None:
        return '.discard(.noCalibration)'
    if now - last < MIN_INTERVAL_AFTER_CALIBRATION:
        return '.discard(.recentCalibration)'
    target = measured + INTERSTITIAL_LAG
    if latest is None:
        return '.wait'
    if latest < target - PAIRING_TOLERANCE:
        return '.wait'
    if latest > target + PAIRING_TOLERANCE:
        return '.discard(.missedWindow)'
    return '.calibrate' if (stable and quiet) else '.wait'


# (label, mode, mg_dl, now, latest, last, stable, quiet)
CASES = [
    ('off ignores everything', 'off', 120, 60, 60, None, True, True),
    ('ask, a minute old', 'ask', 120, 60, 60, None, True, True),
    ('ask, exactly at the window', 'ask', 120, 1200, 1200, None, True, True),
    ('ask, one second past the window', 'ask', 120, 1201, 1201, None, True, True),
    ('ask, calibration made at the same moment', 'ask', 120, 60, 60, 0, True, True),
    ('ask, calibration made a second earlier', 'ask', 120, 60, 60, -1, True, True),
    ('ask, meter clock 601 s ahead', 'ask', 120, -601, None, None, True, True),
    ('ask, meter clock 600 s ahead counts as now', 'ask', 120, -600, None, None, True, True),
    ('ask, 12 hours and a second old', 'ask', 120, 43201, 43201, None, True, True),
    ('ask, 39.9 mg/dL', 'ask', 39.9, 60, 60, None, True, True),
    ('ask, 40 mg/dL', 'ask', 40, 60, 60, None, True, True),
    ('ask, 400 mg/dL', 'ask', 400, 60, 60, None, True, True),
    ('ask, 400.1 mg/dL', 'ask', 400.1, 60, 60, None, True, True),
    ('ask needs no earlier calibration or steady trend', 'ask', 120, 600, None, None, False, False),
    ('automatic, no calibration yet', 'automatic', 120, 600, 600, None, True, True),
    ('automatic, calibration 3599 s before now', 'automatic', 120, 600, 600, 600 - 3599, True, True),
    ('automatic, calibration exactly an hour before now', 'automatic', 120, 600, 600, 600 - 3600, True, True),
    ('automatic, no reading in the last half hour', 'automatic', 120, 600, None, -7200, True, True),
    ('automatic, latest reading 5 s before the window', 'automatic', 120, 600, 295, -7200, True, True),
    ('automatic, latest reading at the start of the window', 'automatic', 120, 600, 300, -7200, True, True),
    ('automatic, latest reading at the target', 'automatic', 120, 660, 600, -7200, True, True),
    ('automatic, latest reading at the end of the window', 'automatic', 120, 900, 900, -7200, True, True),
    ('automatic, latest reading a second past the window', 'automatic', 120, 901, 901, -7200, True, True),
    ('automatic, trend not steady', 'automatic', 120, 660, 600, -7200, False, True),
    ('automatic, sensor noisy', 'automatic', 120, 660, 600, -7200, True, False),
    ('automatic, 39.9 mg/dL', 'automatic', 39.9, 660, 600, -7200, True, True),
    ('automatic, calibration after the measurement', 'automatic', 120, 660, 600, 30, True, True),
]


if __name__ == '__main__':
    for label, mode, mg, now, latest, last, stable, quiet in CASES:
        result = decide(mode, mg, now, latest, last, stable, quiet)
        print('        // %s' % label)
        print('        add(.%s, %s, %d, %s, %s, %s, %s, %s)' % (
            mode, mg if mg != int(mg) else int(mg), now,
            'nil' if latest is None else latest, 'nil' if last is None else last,
            str(stable).lower(), str(quiet).lower(), result))
