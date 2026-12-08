#!/usr/bin/env python3
"""Reference for SensorAccuracyTests (xDrip Tests/GMIStatisticsTests.swift).

A plain Python port of `SensorAccuracyEngine` / `SensorAccuracySummary` (xDrip/SwiftUIViews/Reports/ReportModels.swift), which
follow xDrip+ `Accuracy.evaluateAccuracy` and `BloodTest.evaluateAccuracy`. Python floats are IEEE doubles, so the sums below are
the ones Swift computes when the additions are made in the same order. Run it and copy the printed numbers into the tests.
"""

LAG = 600.0
TOLERANCE = 300.0
THRESHOLD = 100.0


def within(reference, reading, limit):
    diff = abs(reading - reference)
    if reference < THRESHOLD:
        return diff <= limit
    return diff <= reference * limit / 100


def summary(pairs):
    """pairs: list of (reference, reading)."""
    n = float(len(pairs))
    absolute = signed = relative = 0.0
    in15 = in20 = 0
    for reference, reading in pairs:
        absolute += abs(reading - reference)
        signed += reading - reference
        relative += abs(reading - reference) / reference
        in15 += within(reference, reading, 15)
        in20 += within(reference, reading, 20)
    mad = absolute / n
    bias = signed / n
    return {
        "count": len(pairs),
        "mad": mad,
        "bias": bias,
        "mard": relative / n * 100,
        "within15": in15 / n * 100,
        "within20": in20 / n * 100,
        "bias_share": abs(bias) / mad * 100 if mad > 0 else None,
    }


def nearest(target, times):
    """Index of the time closest to target; the earlier one when equally close."""
    best = None
    for i, t in enumerate(times):
        if best is None or abs(t - target) < abs(times[best] - target):
            best = i
    return best


if __name__ == "__main__":
    print("main scenario (checks 100/80/200/150 against readings 112/60/230/100):")
    for k, v in summary([(100, 112), (80, 60), (200, 230), (150, 100)]).items():
        print(f"  {k} = {v!r}")
    print("all low (checks 100/120/90 against 80/100/70):")
    for k, v in summary([(100, 80), (120, 100), (90, 70)]).items():
        print(f"  {k} = {v!r}")
    print("balanced two-pair (100/100 against 110/90):")
    for k, v in summary([(100, 110), (100, 90)]).items():
        print(f"  {k} = {v!r}")
    print("exact:")
    for k, v in summary([(100, 100), (120, 120), (90, 90)]).items():
        print(f"  {k} = {v!r}")
    print("boundaries: 200 vs 230 within15", within(200, 230, 15), "within20", within(200, 230, 20),
          "| 90 vs 105 within15", within(90, 105, 15), "| 90 vs 105.5 within15", within(90, 105.5, 15),
          "| 100 vs 115 within15", within(100, 115, 15), "| 99.9 vs 115 within15", within(99.9, 115, 15))
    print("nearest(600, [480, 780]) ->", nearest(600, [480, 780]), "(120 s against 180 s)")
    print("nearest(600, [420, 780]) ->", nearest(600, [420, 780]), "(180 s against 180 s: the earlier one wins)")
    print("report scenario: old (100 vs 110), new (100 vs 90), none (100 vs 100):")
    for k, v in summary([(100, 110), (100, 90), (100, 100)]).items():
        print(f"  {k} = {v!r}")
