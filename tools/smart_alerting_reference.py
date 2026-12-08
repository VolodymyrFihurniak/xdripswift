#!/usr/bin/env python3
"""Reference for the numbers in SmartAlertingTests (xDrip/Managers/Alerts/AlertKind.swift, enum SmartAlerting).

A line-by-line port of the Swift rule, itself adapted from xDrip+ `BgReading.trendingToAlertEnd`
(NightscoutFoundation/xDrip, GPL-3.0):

    low:  newest - previous > 4  or  newest - before_previous > 10      (mg/dL, readings 5 minutes apart)
    high: previous - newest > 1  or  before_previous - newest > 2

The Swift version picks its references by age (at least 4 and 9 minutes older than the newest reading, at most
10 and 20) and scales each change to exactly 5 and 10 minutes. Run this and copy the printed values into the
tests; never guess them.

    python3 tools/smart_alerting_reference.py
"""

SHORT_WINDOW = 5 * 60
LONG_WINDOW = 10 * 60
SHORT_MIN_GAP = 4 * 60
LONG_MIN_GAP = 9 * 60
SHORT_MAX_GAP = 10 * 60
LONG_MAX_GAP = 20 * 60
LOW_SHORT_RISE = 4.0
LOW_LONG_RISE = 10.0
HIGH_SHORT_FALL = 1.0
HIGH_LONG_FALL = 2.0


def change(readings, window, min_gap, max_gap):
    """readings: list of (seconds, mg/dL), any order. Change scaled to `window` seconds, or None."""
    ordered = sorted((r for r in readings if r[1] > 0), key=lambda r: r[0])
    if not ordered:
        return None
    newest = ordered[-1]
    reference = None
    for r in ordered:  # the last one that is old enough (ordered oldest first)
        if newest[0] - r[0] >= min_gap:
            reference = r
    if reference is None:
        return None
    gap = newest[0] - reference[0]
    if gap > max_gap:
        return None
    return (newest[1] - reference[1]) * (window / gap)


def is_trending_to_end(readings, kind):
    if kind not in ("low", "high"):
        return False
    five = change(readings, SHORT_WINDOW, SHORT_MIN_GAP, SHORT_MAX_GAP)
    ten = change(readings, LONG_WINDOW, LONG_MIN_GAP, LONG_MAX_GAP)
    if five is None or ten is None:
        return False
    if kind == "low":
        return five > LOW_SHORT_RISE or ten > LOW_LONG_RISE
    return -five > HIGH_SHORT_FALL or -ten > HIGH_LONG_FALL


def xdrip_plus(values, kind):
    """xDrip+ itself: values newest first, three readings 5 minutes apart."""
    v0, v1, v2 = values
    if kind == "low":
        return (v0 - v1 > 4) or (v0 - v2 > 10)
    return (v1 - v0 > 1) or (v2 - v0 > 2)


def every(seconds, values):
    """Readings `seconds` apart, the last one at t = 0 (the newest), values oldest first."""
    n = len(values)
    return [(-(n - 1 - i) * seconds, v) for i, v in enumerate(values)]


def show(name, readings, kind):
    five = change(readings, SHORT_WINDOW, SHORT_MIN_GAP, SHORT_MAX_GAP)
    ten = change(readings, LONG_WINDOW, LONG_MIN_GAP, LONG_MAX_GAP)
    print(f"{name:34s} {kind:5s} five={five!r:24} ten={ten!r:24} trending={is_trending_to_end(readings, kind)}")


if __name__ == "__main__":
    # Five-minute sensor, three readings (oldest first).
    show("low rising 5 in 5 min", every(300, [60, 62, 67]), "low")
    show("low rising slowly", every(300, [60, 62, 65]), "low")
    show("low long rule only", every(300, [55, 63, 65.5]), "low")
    show("low exactly 4 in 5, 6 in 10", every(300, [58, 60, 64]), "low")
    show("low falling", every(300, [67, 62, 60]), "low")
    show("high falling 1.5 in 5", every(300, [199, 199, 197.5]), "high")
    show("high exactly 1 and 2", every(300, [200, 199, 198]), "high")
    show("high 1.1 in 5", every(300, [200, 199, 197.9]), "high")
    show("high long rule only", every(300, [200, 197.5, 197.9]), "high")
    show("high rising", every(300, [190, 195, 200]), "high")
    print("xDrip+ high exactly 1 and 2:", xdrip_plus([198, 199, 200], "high"))
    print("xDrip+ low long rule only:", xdrip_plus([65.5, 63, 55], "low"))

    # One-minute sensor: 11 readings, the newest at t = 0.
    rising_09 = [round(60 + 0.9 * i, 10) for i in range(11)]
    rising_07 = [round(60 + 0.7 * i, 10) for i in range(11)]
    falling_03 = [round(200 - 0.3 * i, 10) for i in range(11)]
    flat_high = [200.0] * 11
    show("1-min low rising 0.9/min", every(60, rising_09), "low")
    show("1-min low rising 0.7/min", every(60, rising_07), "low")
    show("1-min high falling 0.3/min", every(60, falling_03), "high")
    show("1-min high flat", every(60, flat_high), "high")

    # A lost packet on a five-minute sensor: the reading 5 minutes ago is missing.
    lost = [(-900, 60), (-600, 61), (0, 66)]
    show("lost packet, low 5 in 10 min", lost, "low")
    print("xDrip+ on the same three readings (no scaling):", xdrip_plus([66, 61, 60], "low"))

    # Not enough readings: only two, 5 minutes apart.
    show("two readings only", [(-300, 60), (0, 80)], "low")
    # The only older reading is 25 minutes old.
    show("reference too old", [(-1500, 60), (-1200, 60), (0, 80)], "low")
    # Urgent kinds never apply.
    show("very low rising fast", every(300, [40, 50, 60]), "verylow")
    # Unsorted input and a zero reading.
    show("unsorted", [(0, 67), (-600, 60), (-300, 62)], "low")
    show("newest is zero", every(300, [60, 62, 0]), "low")
    # A zero reading in between is ignored.
    show("zero in between ignored", [(-600, 60), (-300, 0), (0, 67)], "low")
    # Jitter: 4.5 and 9.5 minute gaps.
    show("jittered gaps", [(-570, 60), (-270, 62), (0, 67)], "low")
