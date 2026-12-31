#!/usr/bin/env python3
"""Reference values for the watch treatment marks (`WatchTreatmentTests`).

A separate Python port of the phone chart's treatment placement
(`GlucoseChartStateManager.makeTreatmentPoints`, `closestYAxisValue`, `treatmentSeparationOffset`)
and of the watch's amount steps. The Swift code on the watch has to give the same numbers.

Run: python3 tools/watch_treatment_reference.py
"""

import bisect
import math

T0 = 1_800_000_000.0
MARKER_OFFSET = 18.0          # ConstantsGlucoseChart.defaultOffsetTreatmentPositionFromBgMarker
DOSE_MULTIPLIER = 1.6         # ConstantsGlucoseChart.doseTreatmentOffsetMultiplier
NOTE_MULTIPLIER = 0.0         # ConstantsGlucoseChart.noteLabelOffsetMultiplier


def separation_offset(maximum):
    maximum = 38.0 if maximum is None else maximum
    if 0 <= maximum < 200:
        return MARKER_OFFSET
    if 200 <= maximum < 300:
        return MARKER_OFFSET + 5
    return MARKER_OFFSET + 15


def glucose_at(when, readings):
    """readings: (date, value) ascending."""
    if not readings:
        return 120.0
    if when <= readings[0][0]:
        return readings[0][1]
    if when >= readings[-1][0]:
        return readings[-1][1]
    dates = [d for d, _ in readings]
    upper = bisect.bisect_right(dates, when)
    (d0, v0), (d1, v1) = readings[upper - 1], readings[upper]
    if d1 - d0 <= 0:
        return v0
    return v0 + (v1 - v0) * (when - d0) / (d1 - d0)


def y_value(kind, when, value, readings):
    dose = separation_offset(max((v for _, v in readings), default=None)) * DOSE_MULTIPLIER
    if kind == "carbs":
        return glucose_at(when, readings) + dose
    if kind in ("insulin", "basalInjection"):
        return glucose_at(when, readings) - dose
    if kind == "note":
        return glucose_at(when, readings) + separation_offset(max((v for _, v in readings), default=None)) * NOTE_MULTIPLIER
    if kind == "bgCheck":
        return value
    raise ValueError(kind)


def stepped(value, direction, step, low, high, tenths):
    """Moves to the next multiple of `step` in `direction`, then clamps and rounds."""
    ratio = value / step
    if direction > 0:
        moved = (math.floor(ratio + 1e-9) + 1) * step
    else:
        moved = (math.ceil(ratio - 1e-9) - 1) * step
    clamped = min(max(moved, low), high)
    return math.floor(clamped * tenths + 0.5) / tenths


if __name__ == "__main__":
    readings = [(T0, 100.0), (T0 + 300, 140.0), (T0 + 600, 180.0)]
    print("placement, max 180")
    for kind, offset, value in [("carbs", 150, 30), ("insulin", 150, 4), ("basalInjection", 450, 12),
                                ("note", 450, 0), ("bgCheck", 450, 133), ("carbs", -100, 10), ("insulin", 900, 1)]:
        print(f"  {kind:14s} t0{offset:+d} -> {y_value(kind, T0 + offset, value, readings)!r}")
    for maximum in (199.0, 200.0, 299.0, 300.0):
        series = [(T0, maximum), (T0 + 300, maximum)]
        print(f"  carbs, max {maximum}: {y_value('carbs', T0 + 150, 1, series)!r}; insulin {y_value('insulin', T0 + 150, 1, series)!r}")
    print(f"  no readings: carbs {y_value('carbs', T0, 1, [])!r}")
    print("steps")
    for label, value, direction in [("carbs", 1, 1), ("carbs", 6, 1), ("carbs", 5, -1), ("carbs", 20, -1),
                                    ("carbs", 300, 1), ("insulin", 2, 1), ("insulin", 0.1, 1),
                                    ("insulin", 2.3, -1), ("insulin", 0.5, -1), ("insulin", 50, 1)]:
        step, low, high, tenths = (5, 1, 300, 1) if label == "carbs" else (0.5, 0.1, 50, 10)
        print(f"  {label} {value} {direction:+d} -> {stepped(value, direction, step, low, high, tenths)}")
