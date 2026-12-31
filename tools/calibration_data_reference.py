#!/usr/bin/env python3
"""Expected values of the calibration data screen tests (Sibionics2RegistrationAndDeliveryTests).

Python port of what the Swift code does for the fixtures of those tests. Every fixture pairs its fingersticks with
the same sensor value (100 mg/dL), so the weighted fit has no solution and `repairDegenerateFit` leaves the plain
offset `bg - sensor value`. xDrip+ mode evaluates a reading with the newest calibration before it.

Run: python3 tools/calibration_data_reference.py
"""

SENSOR = 100.0
FIRST_BG, SECOND_BG = 110.0, 130.0


def offset(bg, sensor=SENSOR):
    return bg - sensor


def curve(points, minimum_span=36.0, samples=41):
    """`CalibrationData.build`: 15 % of the span (at least `minimum_span`) beyond the outermost points."""
    low, high = min(points), max(points)
    half = max(high - low, minimum_span) * 0.65
    start = max((low + high) / 2 - half, 1.0)
    step = ((low + high) / 2 + half - start) / (samples - 1)
    return [start + step * index for index in range(samples)]


def table(applying_intercept, fingersticks):
    """Model, |model - fingerstick| and their mean and largest value over `fingersticks`."""
    model = SENSOR + applying_intercept
    errors = [abs(model - bg) for bg in fingersticks]
    return model, [model - bg for bg in fingersticks], sum(errors) / len(errors), max(errors)


def main():
    first, second = offset(FIRST_BG), offset(SECOND_BG)
    print("offsets first/second:", first, second)
    print("off -> readings of the first curve: 100 ->", 100 + first, " 110 ->", 110 + first)
    print("on  -> readings of the second curve: 100 ->", 100 + second, " 110 ->", 110 + second)
    print("edit to 150: intercept", offset(150), "readings", 100 + offset(150), 110 + offset(150))
    print("move to base+60 with 120: intercept", offset(120), "readings", 100 + offset(120), 110 + offset(120))
    print("table, newest first:", table(second, [SECOND_BG, FIRST_BG]))
    print("table, second switched off (only the first counts):", table(first, [FIRST_BG]))
    samples = curve([SENSOR, SENSOR])
    print("curve:", len(samples), "from", samples[0], "->", samples[0] + second, "to", samples[-1], "->", samples[-1] + second)
    print("older point: only the two of the last 4 days count:", table(second, [SECOND_BG, FIRST_BG])[2])


if __name__ == "__main__":
    main()
