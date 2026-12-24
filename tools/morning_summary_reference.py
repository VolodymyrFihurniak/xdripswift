#!/usr/bin/env python3
"""Expected values for the morning summary tests (xDrip Tests/CustomRemindersTests.swift).

A Python port of `MorningSummaryPlanner` (xDrip/Managers/Reminders/CustomReminders.swift), of the range
percentages of `GlucoseRangeDistribution` (largest remainder) and of the episode count of
`GlucoseReportInsights.episodeStarts`. Run it and compare with the numbers in the tests.
"""

import datetime as dt
from zoneinfo import ZoneInfo

GAP_LIMIT = 15 * 60
MINIMUM_COVERED = 3600
EPISODE_GAP = 15 * 60
MINIMUM_VALUE = 38
MAXIMUM_VALUE = 450


def night(now, night_start_minutes, send_minutes, zone):
    """`night(at:settings:calendar:)` for times that exist on the day (no time in the skipped hour)."""
    local = now.astimezone(zone)

    def at(day, minutes):
        return dt.datetime(day.year, day.month, day.day, minutes // 60, minutes % 60, tzinfo=zone)

    send = at(local.date(), send_minutes)
    if send <= local:
        send = at(local.date() + dt.timedelta(days=1), send_minutes)
    start = at(send.date(), night_start_minutes)
    if start >= send:
        start = at(send.date() - dt.timedelta(days=1), night_start_minutes)
    return (start, send) if start <= local else None


def allocate(values, total=100):
    """`ProportionalIntegerAllocator.allocate`."""
    value_total = sum(values)
    scaled = [value / value_total * total for value in values]
    result = [int(value // 1) for value in scaled]
    remainders = [value - int(value // 1) for value in scaled]
    order = sorted(range(len(values)), key=lambda index: -remainders[index])
    ranked = []
    group = 0
    while group < len(order):
        end = group + 1
        while end < len(order) and abs(remainders[order[group]] - remainders[order[end]]) <= 1e-12:
            end += 1
        ranked += sorted(order[group:end])
        group = end
    for index in ranked[: max(0, total - sum(result))]:
        result[index] += 1
    return result


def summary(readings, start, send, low=70.0, high=180.0):
    """`summary(readings:night:lowLimit:highLimit:)`; readings are (seconds, mg/dL), ascending."""
    samples = [(t, v) for t, v in readings if start <= t <= send and MINIMUM_VALUE <= v <= MAXIMUM_VALUE]
    if not samples:
        return None
    missing = 0
    previous = start
    for t, _ in samples:
        if t - previous > GAP_LIMIT:
            missing += t - previous
        previous = t
    last = samples[-1][0]
    if last - start - missing < MINIMUM_COVERED:
        return None
    values = [v for _, v in samples]
    counts = [sum(v < low for v in values), sum(low <= v <= high for v in values), sum(v > high for v in values)]
    episodes = 0
    last_low = None
    for t, v in samples:
        if v < low:
            if last_low is None or t - last_low > EPISODE_GAP:
                episodes += 1
            last_low = t
    lowest = min(samples, key=lambda s: s[1])
    highest = max(samples, key=lambda s: s[1])
    percentages = [count / len(values) * 100 for count in counts]
    return {
        "count": len(values), "in_range_percent": allocate(percentages)[1], "average": sum(values) / len(values),
        "lowest": (lowest[0] - start, lowest[1]), "highest": (highest[0] - start, highest[1]),
        "episodes": episodes, "missing": missing, "last": last - start,
    }


def night_series():
    """The night of `testSummaryOfANightWithAGapAndTwoLows`: one reading every 5 minutes, none from 125 to 175."""
    values = {60: 60, 65: 60, 70: 60, 75: 60, 200: 210, 300: 65, 305: 65, 400: 181}
    return [(minute * 60, values.get(minute, 110)) for minute in range(5, 471, 5) if not 120 < minute < 180]


def iso(moment):
    return moment.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), int(moment.timestamp())


def main():
    utc = ZoneInfo("UTC")
    kyiv = ZoneInfo("Europe/Kyiv")
    print("windows (start, send):")
    cases = [
        ("noon", dt.datetime(2026, 12, 8, 12, 0, tzinfo=utc), 23 * 60, 7 * 60, utc),
        ("evening", dt.datetime(2026, 12, 8, 23, 30, tzinfo=utc), 23 * 60, 7 * 60, utc),
        ("small hours", dt.datetime(2026, 12, 9, 3, 0, tzinfo=utc), 23 * 60, 7 * 60, utc),
        ("at the send time", dt.datetime(2026, 12, 9, 7, 0, tzinfo=utc), 23 * 60, 7 * 60, utc),
        ("same day", dt.datetime(2026, 12, 9, 5, 0, tzinfo=utc), 60, 9 * 60, utc),
        ("Kyiv spring forward", dt.datetime(2027, 3, 28, 1, 0, tzinfo=kyiv), 23 * 60, 7 * 60, kyiv),
    ]
    for name, now, start_minutes, send_minutes, zone in cases:
        result = night(now, start_minutes, send_minutes, zone)
        if result is None:
            print(" ", name, "now", iso(now), "-> none")
        else:
            start, send = result
            print(" ", name, "now", iso(now), "->", iso(start), iso(send), "length", send.timestamp() - start.timestamp())

    print("night of the gap and two lows:", summary(night_series(), 0, 8 * 3600))
    print("55 minutes:", summary([(m * 60, 100) for m in range(5, 56, 5)], 0, 8 * 3600))
    print("60 minutes:", summary([(m * 60, 100) for m in range(5, 61, 5)], 0, 8 * 3600))
    gaps = [(m * 60, 100) for m in (0, 15, 30, 45, 60, 76, 90)]
    print("gaps of 15 and 16 minutes:", summary(gaps, 0, 8 * 3600))
    dirty = [(-300, 50)] + [(m * 60, 100) for m in range(0, 61, 10)] + [(65 * 60, 30), (70 * 60, 500), (9 * 3600, 40)]
    print("values and times outside:", summary(dirty, 0, 8 * 3600))
    thirds = [(0, 60), (600, 100), (1200, 200)] + [(t, 100) for t in (1800, 2400, 3000)] + [(3600, 100)]
    print("percent rounding:", summary(thirds, 0, 8 * 3600))


if __name__ == "__main__":
    main()
