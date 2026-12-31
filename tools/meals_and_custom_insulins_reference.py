#!/usr/bin/env python3
"""Expected numbers for the meal composition and custom insulin tests in `ExperimentalFeaturesTests.swift`.

A Python port of `InsulinCurveCatalogue.timingCurve` / `normalize`, `InsulinCurveMath`, the `InsulinActivityStack`
dose functions and the rounding of `MealComposition`. Run it and compare with the tests.
"""
import math


def swift_round(value):
    """`Double.rounded()`: half away from zero."""
    return math.floor(value + 0.5) if value >= 0 else -math.floor(-value + 0.5)


def normalize(points, fallback):
    cleaned, seen = [], set()
    clamped = [(max(0, m), min(max(a, 0.0), 1.0)) for m, a in points]
    for _, (minute, activity) in sorted(enumerate(clamped), key=lambda e: (e[1][0], e[0])):
        if minute not in seen:
            seen.add(minute)
            cleaned.append((minute, activity))
    if cleaned[0][0] != 0:
        cleaned.insert(0, (0, 0.0))
    else:
        cleaned[0] = (0, 0.0)
    last_minute, last_activity = cleaned[-1]
    end = max(last_minute, fallback)
    if last_activity > 0:
        cleaned.append((max(end, last_minute), 0.0))
    elif last_minute < end:
        cleaned.append((end, 0.0))
    return cleaned


def timing_curve(duration, onset, peak, shoulder, late_tail):
    safe = max(duration, max(peak + 30, 120))
    rise = min(max(int(swift_round(onset + (peak - onset) * 0.45)), onset), peak)
    shoulder_minute = min(max(int(swift_round(peak + (safe - peak) * 0.28)), peak), safe)
    tail_minute = min(max(int(swift_round(peak + (safe - peak) * 0.68)), shoulder_minute), safe)
    return normalize([(0, 0), (max(onset, 0), 0.16), (rise, 0.62), (max(peak, onset + 1), 1),
                      (shoulder_minute, min(max(shoulder, 0.2), 0.95)), (tail_minute, min(max(late_tail, 0.05), 0.6)),
                      (safe, 0)], safe)


def custom_curve(basal, onset, peak, duration):
    return timing_curve(duration, onset, peak, 0.7 if basal else 0.65, 0.42 if basal else 0.2)


def interpolate(points, minute):
    if minute <= points[0][0]:
        return points[0][1]
    if minute >= points[-1][0]:
        return points[-1][1]
    upper = next(i for i, p in enumerate(points) if p[0] >= minute)
    if upper == 0:
        return points[0][1]
    lower_point, upper_point = points[upper - 1], points[upper]
    span = max(upper_point[0] - lower_point[0], 1)
    progress = min(max((minute - lower_point[0]) / span, 0.0), 1.0)
    return lower_point[1] + (upper_point[1] - lower_point[1]) * progress


def integrate(points, up_to):
    if len(points) < 2 or up_to <= points[0][0]:
        return 0.0
    area = 0.0
    for (start_minute, start_activity), (end_minute, end_activity) in zip(points, points[1:]):
        if up_to <= start_minute:
            break
        segment_end = min(up_to, end_minute)
        width = segment_end - start_minute
        if width <= 0:
            continue
        fraction = min(max((segment_end - start_minute) / max(end_minute - start_minute, 1), 0.0), 1.0)
        activity = start_activity + (end_activity - start_activity) * fraction
        area += (start_activity + activity) * 0.5 * width
        if up_to <= end_minute:
            break
    return area


def remaining(units, points, minutes):
    end = points[-1][0]
    if units <= 0 or minutes < 0 or minutes >= end:
        return 0.0
    total = integrate(points, end)
    return units * (1 - min(max(integrate(points, minutes) / total, 0.0), 1.0))


def one_decimal(value):
    return swift_round(value * 10) / 10


def main():
    bolus = custom_curve(False, 20, 90, 360)
    basal = custom_curve(True, 90, 480, 1440)
    print("bolus curve 20/90/360:", bolus)
    print("basal curve 90/480/1440:", basal)
    for minutes in (0, 90, 120, 200, 359):
        print(f"remaining of 4 U after {minutes} min: {remaining(4, bolus, minutes):.6f}")
    # Foods of the FoodLibrary test table: carbs, protein and fat per 100 g.
    for name, per100, grams in (("Apple", (11.4, 0.3, 0.2), 182.0), ("Banana", (20.2, 1.1, 0.3), 59.0)):
        print(name, grams, "g:", [one_decimal(v * grams / 100) for v in per100])
    print("apple as logged and the library banana, carbs:", f"{one_decimal(11.4 * 182 / 100) + 20.2 * 59 / 100:.6f}")
    print("protein of the two:", one_decimal(0.3 * 182 / 100) + one_decimal(1.1 * 59 / 100))
    print("fat of the two:", one_decimal(0.2 * 182 / 100) + one_decimal(0.3 * 59 / 100))


if __name__ == "__main__":
    main()
